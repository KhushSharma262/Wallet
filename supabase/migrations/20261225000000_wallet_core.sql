begin;

create schema if not exists private;

create table public.users (
  id uuid primary key references auth.users (id),
  display_name text not null check (char_length(display_name) between 1 and 50),
  created_at timestamptz not null default now()
);

create table public.couple_wallets (
  id uuid primary key default gen_random_uuid(),
  status text not null default 'pending'
    check (status in ('pending', 'active', 'inactive')),
  created_by uuid not null references public.users (id),
  created_at timestamptz not null default now(),
  activated_at timestamptz,
  deactivated_at timestamptz
);

create table public.wallet_members (
  wallet_id uuid not null references public.couple_wallets (id),
  user_id uuid not null references public.users (id),
  slot smallint not null check (slot in (1, 2)),
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  primary key (wallet_id, user_id),
  unique (wallet_id, slot)  -- never more than two people per wallet
);

-- one active wallet per user
create unique index wallet_members_one_active
  on public.wallet_members (user_id) where left_at is null;

create table public.invitations (
  id uuid primary key default gen_random_uuid(),
  wallet_id uuid not null references public.couple_wallets (id),
  code_hash bytea not null unique check (octet_length(code_hash) = 32),
  created_by uuid not null references public.users (id),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz,
  used_at timestamptz,
  used_by uuid references public.users (id),
  check (expires_at > created_at),
  check ((used_at is null) = (used_by is null)),
  check (used_by <> created_by)
);

create unique index invitations_one_open
  on public.invitations (wallet_id)
  where used_at is null and revoked_at is null;

-- profile row for every new account
create function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.users (id, display_name)
  values (new.id, left(coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
    nullif(split_part(new.email, '@', 1), ''),
    'User'), 50));
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

insert into public.users (id, display_name)
select id, left(coalesce(nullif(split_part(email, '@', 1), ''), 'User'), 50)
from auth.users;

-- membership checks used by RLS
create function private.is_wallet_member(target uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.wallet_members
    where wallet_id = target and user_id = auth.uid() and left_at is null);
$$;

create function private.shares_wallet(other uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.wallet_members me
    join public.wallet_members them using (wallet_id)
    where me.user_id = auth.uid() and them.user_id = other
      and me.left_at is null and them.left_at is null);
$$;

revoke all on all functions in schema private from public;
grant usage on schema private to authenticated;
grant execute on function private.is_wallet_member(uuid),
  private.shares_wallet(uuid) to authenticated;

alter table public.users enable row level security;
alter table public.couple_wallets enable row level security;
alter table public.wallet_members enable row level security;
alter table public.invitations enable row level security;

revoke all on public.users, public.couple_wallets,
  public.wallet_members, public.invitations from anon, authenticated;

grant select on public.users, public.couple_wallets,
  public.wallet_members to authenticated;
grant update (display_name) on public.users to authenticated;

create policy users_select on public.users for select to authenticated
  using (id = (select auth.uid()) or private.shares_wallet(id));
create policy users_update on public.users for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy wallets_select on public.couple_wallets for select to authenticated
  using (private.is_wallet_member(id));
create policy members_select on public.wallet_members for select to authenticated
  using (private.is_wallet_member(wallet_id));

commit;
