begin;
do $$
declare
  u1 uuid := gen_random_uuid();
  u2 uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  tok text := gen_random_uuid()::text;
  n int;
begin
  insert into auth.users (id, email) values
    (u1, u1 || '@test.local'), (u2, u2 || '@test.local');
  insert into public.couple_wallets (id, status, created_by) values (w, 'active', u1);
  insert into public.wallet_members (wallet_id, user_id, slot) values (w, u1, 1), (w, u2, 2);

  set local role authenticated;
  perform set_config('request.jwt.claims', json_build_object('sub', u1)::text, true);
  perform public.add_transaction(gen_random_uuid(), 'expense', 500, 'Medicine',
    p_is_emergency => true, p_emergency_reason => 'Urgent');
  perform public.register_device_token(tok, 'android');
  perform set_config('request.jwt.claims', json_build_object('sub', u2)::text, true);
  perform public.register_device_token(tok, 'android');

  reset role;
  select count(*) into n from public.notifications
  where recipient_id = u2 and type = 'emergency' and important;
  if n <> 1 then raise exception 'FAIL: emergency not important'; end if;
  select count(*) into n from public.device_tokens where token = tok and user_id = u2;
  if n <> 1 then raise exception 'FAIL: token owner'; end if;
  if has_function_privilege('anon', 'public.register_device_token(text,text)', 'execute')
  then raise exception 'FAIL: anon can register'; end if;
  if not has_table_privilege('service_role', 'public.notification_outbox', 'update')
  then raise exception 'FAIL: service_role grants'; end if;
end $$;
rollback;
select 'Review fix tests passed' as result;
