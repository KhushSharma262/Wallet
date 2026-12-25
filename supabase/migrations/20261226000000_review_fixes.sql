begin;

-- every partner notification is important, including emergencies
create or replace function private.notify_partner(p_wallet uuid, p_type text, p_title text, p_body text)
returns void language sql security definer set search_path = '' as $$
  with n as (
    insert into public.notifications
      (wallet_id, recipient_id, type, title, body, important)
    select p_wallet, user_id, p_type, p_title, p_body, true
    from public.wallet_members
    where wallet_id = p_wallet and user_id <> auth.uid() and left_at is null
    returning id)
  insert into public.notification_outbox (notification_id, channel)
  select id, 'push' from n;
$$;

-- only what the notification Edge Function needs
grant select on public.users, public.notifications to service_role;
grant select, insert, update on public.notification_outbox to service_role;
grant select, delete on public.device_tokens to service_role;

-- a device token belongs to whoever signed in on that device last
create function public.register_device_token(p_token text, p_platform text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if coalesce(trim(p_token), '') = '' then raise exception 'Token is required'; end if;
  insert into public.device_tokens (user_id, token, platform)
  values (auth.uid(), p_token, p_platform)
  on conflict (token) do update
  set user_id = excluded.user_id, platform = excluded.platform, last_seen_at = now();
end $$;

revoke all on function public.register_device_token(text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.register_device_token(text, text) to authenticated;

commit;
