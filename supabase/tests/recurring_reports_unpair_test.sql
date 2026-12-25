begin;
do $$
declare
  u1 uuid := gen_random_uuid();
  u2 uuid := gen_random_uuid();
  w uuid := gen_random_uuid();
  today date := (now() at time zone 'Asia/Kolkata')::date;
  big uuid; small uuid; occ uuid; res jsonb; n int;
begin
  if private.due_on_or_after('2027-01-31', 'monthly', '2027-02-01') <> '2027-02-28'
     or private.due_on_or_after('2027-01-31', 'monthly', '2027-03-01') <> '2027-03-31'
  then raise exception 'FAIL: month-end dates'; end if;

  insert into auth.users (id, email) values
    (u1, u1 || '@test.local'), (u2, u2 || '@test.local');
  insert into public.couple_wallets (id, status, created_by) values (w, 'active', u1);
  insert into public.wallet_members (wallet_id, user_id, slot) values (w, u1, 1), (w, u2, 2);

  set local role authenticated;
  perform set_config('request.jwt.claims', json_build_object('sub', u1)::text, true);

  big := public.create_recurring('expense', 500, 'Rent', 'monthly', today);
  small := public.create_recurring('expense', 50, 'Milk', 'daily', today);
  if public.generate_due_occurrences() <> 2 then raise exception 'FAIL: generate'; end if;
  if public.generate_due_occurrences() <> 0 then raise exception 'FAIL: duplicates'; end if;

  select id into occ from public.recurring_occurrences where recurring_id = big;
  res := public.decide_occurrence(occ, true);
  if res ->> 'status' <> 'pending' then raise exception 'FAIL: approval bypassed'; end if;
  select id into occ from public.recurring_occurrences where recurring_id = small;
  res := public.decide_occurrence(occ, true);
  if res ->> 'status' <> 'recorded' then raise exception 'FAIL: small expense'; end if;
  begin
    perform public.decide_occurrence(occ, true);
    raise exception 'FAIL: decided twice';
  exception when raise_exception then
    if sqlerrm <> 'Already decided' then raise; end if;
  end;

  res := public.monthly_report(today);
  if (res ->> 'expense')::numeric <> 50 or (res -> 'members' -> 0 ->> 'share')::numeric <> 50
  then raise exception 'FAIL: report %', res; end if;
  select count(*) into n from public.calendar_days(today) where day = today and expense = 50;
  if n <> 1 then raise exception 'FAIL: calendar'; end if;

  perform public.unpair_wallet();
  select count(*) into n from public.transactions;
  if n <> 0 then raise exception 'FAIL: history visible after unpair'; end if;

  perform set_config('request.jwt.claims', json_build_object('sub', u2)::text, true);
  select count(*) into n from public.notifications where type = 'unpaired';
  if n <> 1 then raise exception 'FAIL: partner not told'; end if;

  reset role;
  select count(*) into n from public.approval_requests where wallet_id = w and status = 'pending';
  if n <> 0 then raise exception 'FAIL: request still pending'; end if;
  select count(*) into n from public.transactions where wallet_id = w;
  if n <> 1 then raise exception 'FAIL: history lost'; end if;
end $$;
rollback;
select 'Recurring, report and unpair tests passed' as result;
