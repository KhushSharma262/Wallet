begin;
do $$
declare
  u1 uuid := gen_random_uuid();
  u2 uuid := gen_random_uuid();
  u3 uuid := gen_random_uuid();
  u4 uuid := gen_random_uuid();
  wa uuid := gen_random_uuid();
  wb uuid := gen_random_uuid();
  old uuid := gen_random_uuid();
  n int;
begin
  insert into auth.users (id, email) values
    (u1, u1 || '@test.local'), (u2, u2 || '@test.local'),
    (u3, u3 || '@test.local'), (u4, u4 || '@test.local');
  insert into public.couple_wallets (id, status, created_by) values
    (wa, 'active', u1), (wb, 'pending', u3), (old, 'inactive', u1);
  insert into public.wallet_members (wallet_id, user_id, slot, left_at) values
    (old, u1, 1, now()), (old, u4, 2, now()),
    (wa, u1, 1, null), (wa, u2, 2, null), (wb, u3, 1, null);

  begin
    insert into public.wallet_members values (wb, u2, 2);
    raise exception 'FAIL: two active wallets';
  exception when unique_violation then null;
  end;
  begin
    insert into public.wallet_members values (wa, u4, 2);
    raise exception 'FAIL: third member';
  exception when unique_violation then null;
  end;
  begin
    insert into public.invitations
      (wallet_id, code_hash, created_by, expires_at, used_at, used_by)
    values (wb, sha256('x'), u3, now() + interval '1 day', now(), u3);
    raise exception 'FAIL: self join';
  exception when check_violation then null;
  end;

  set local role authenticated;

  perform set_config('request.jwt.claims', json_build_object('sub', u2)::text, true);
  select count(*) into n from public.couple_wallets;
  if n <> 1 then raise exception 'FAIL: new partner sees % wallets', n; end if;
  select count(*) into n from public.wallet_members;
  if n <> 2 then raise exception 'FAIL: new partner sees % members', n; end if;
  select count(*) into n from public.users;
  if n <> 2 then raise exception 'FAIL: new partner sees % users', n; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', u3)::text, true);
  select count(*) into n from public.couple_wallets where id <> wb;
  if n <> 0 then raise exception 'FAIL: cross-wallet access'; end if;

  begin
    insert into public.wallet_members values (wa, u3, 2);
    raise exception 'FAIL: client can add members';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.invitations;
    raise exception 'FAIL: client can read invitations';
  exception when insufficient_privilege then null;
  end;

  set local role anon;
  begin
    perform 1 from public.users;
    raise exception 'FAIL: anonymous access';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
select 'All security tests passed' as result;
