alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on functions from anon, authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated, service_role;



SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "private";


ALTER SCHEMA "private" OWNER TO "postgres";


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "private"."block_change"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  raise exception 'Audit history cannot be changed';
end $$;


ALTER FUNCTION "private"."block_change"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."create_wallet_settings"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.wallet_settings (wallet_id) values (new.id);
  return new;
end $$;


ALTER FUNCTION "private"."create_wallet_settings"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."due_on_or_after"("p_start" "date", "p_freq" "text", "p_from" "date") RETURNS "date"
    LANGUAGE "sql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
  select min(d) from (
    select (p_start + n * case p_freq
      when 'daily' then interval '1 day' when 'weekly' then interval '1 week'
      when 'monthly' then interval '1 month' else interval '1 year' end)::date as d
    from generate_series(0, greatest(p_from - p_start, 0) + 1) n) s
  where d >= p_from;
$$;


ALTER FUNCTION "private"."due_on_or_after"("p_start" "date", "p_freq" "text", "p_from" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."handle_new_user"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.users (id, display_name)
  values (new.id, left(coalesce(
    nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
    nullif(split_part(new.email, '@', 1), ''),
    'User'), 50));
  return new;
end $$;


ALTER FUNCTION "private"."handle_new_user"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."is_wallet_member"("target" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (
    select 1 from public.wallet_members
    where wallet_id = target and user_id = auth.uid() and left_at is null);
$$;


ALTER FUNCTION "private"."is_wallet_member"("target" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."issue_invitation"("target" "uuid") RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  code text := upper(encode(extensions.gen_random_bytes(8), 'hex'));
begin
  update public.invitations set revoked_at = now()
  where wallet_id = target and used_at is null and revoked_at is null;

  insert into public.invitations (wallet_id, code_hash, created_by, expires_at)
  values (target, sha256(convert_to(code, 'UTF8')), auth.uid(),
          now() + interval '24 hours');
  return code;
end $$;


ALTER FUNCTION "private"."issue_invitation"("target" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."log_transaction"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.transaction_audit_logs
    (wallet_id, transaction_id, actor_id, action, old_data, new_data)
  values (new.wallet_id, new.id, coalesce(auth.uid(), new.created_by),
    case when tg_op = 'INSERT' then 'created'
         when old.deleted_at is null and new.deleted_at is not null then 'deleted'
         else 'edited' end,
    case when tg_op = 'UPDATE' then to_jsonb(old) end,
    to_jsonb(new));
  return new;
end $$;


ALTER FUNCTION "private"."log_transaction"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."my_active_wallet"() RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_wallet uuid;
begin
  select w.id into v_wallet
  from public.couple_wallets w
  join public.wallet_members m on m.wallet_id = w.id
  where m.user_id = auth.uid() and m.left_at is null and w.status = 'active'
  for update of w;  -- one money operation at a time per wallet
  if v_wallet is null then raise exception 'Connect with your partner first'; end if;
  return v_wallet;
end $$;


ALTER FUNCTION "private"."my_active_wallet"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."my_pending_wallet"() RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  wallet uuid;
begin
  select w.id into wallet
  from public.couple_wallets w
  join public.wallet_members m on m.wallet_id = w.id
  where m.user_id = auth.uid() and m.left_at is null and w.status = 'pending'
  for update of w;

  if wallet is null then raise exception 'No pending wallet'; end if;
  return wallet;
end $$;


ALTER FUNCTION "private"."my_pending_wallet"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."notify_partner"("p_wallet" "uuid", "p_type" "text", "p_title" "text", "p_body" "text") RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  with n as (
    insert into public.notifications
      (wallet_id, recipient_id, type, title, body, important)
    select p_wallet, user_id, p_type, p_title, p_body, p_type <> 'emergency'
    from public.wallet_members
    where wallet_id = p_wallet and user_id <> auth.uid() and left_at is null
    returning id)
  insert into public.notification_outbox (notification_id, channel)
  select id, 'push' from n;
$$;


ALTER FUNCTION "private"."notify_partner"("p_wallet" "uuid", "p_type" "text", "p_title" "text", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."set_split"("p_tx" "uuid", "p_percent" numeric) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  t public.transactions;
  v_pct numeric(5,2) := p_percent;
  v_mine numeric(12,2);
  v_old jsonb;
  v_new jsonb;
begin
  select * into t from public.transactions where id = p_tx;
  select jsonb_agg(to_jsonb(s) order by user_id) into v_old
  from public.transaction_splits s where transaction_id = p_tx;

  delete from public.transaction_splits where transaction_id = p_tx;

  if v_pct is not null then
    if t.type <> 'expense' then raise exception 'Only expenses can be split'; end if;
    v_mine := round(t.amount * v_pct / 100, 2);
    insert into public.transaction_splits
    select p_tx, t.wallet_id, user_id,
      case when user_id = t.created_by then v_pct else 100 - v_pct end,
      case when user_id = t.created_by then v_mine else t.amount - v_mine end
    from public.wallet_members
    where wallet_id = t.wallet_id and left_at is null;
  end if;

  select jsonb_agg(to_jsonb(s) order by user_id) into v_new
  from public.transaction_splits s where transaction_id = p_tx;

  if v_old is distinct from v_new then
    insert into public.transaction_audit_logs
      (wallet_id, transaction_id, actor_id, action, old_data, new_data)
    values (t.wallet_id, p_tx, auth.uid(), 'split', v_old, v_new);
  end if;
end $$;


ALTER FUNCTION "private"."set_split"("p_tx" "uuid", "p_percent" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "private"."shares_wallet"("other" "uuid") RETURNS boolean
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select exists (
    select 1 from public.wallet_members me
    join public.wallet_members them using (wallet_id)
    where me.user_id = auth.uid() and them.user_id = other
      and me.left_at is null and them.left_at is null);
$$;


ALTER FUNCTION "private"."shares_wallet"("other" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."add_comment"("p_transaction_id" "uuid", "p_body" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  v_id uuid;
begin
  perform 1 from public.transactions
  where id = p_transaction_id and wallet_id = v_wallet and deleted_at is null;
  if not found then raise exception 'Transaction not found'; end if;

  insert into public.transaction_comments (wallet_id, transaction_id, author_id, body)
  values (v_wallet, p_transaction_id, auth.uid(), trim(p_body))
  returning id into v_id;
  return v_id;
end $$;


ALTER FUNCTION "public"."add_comment"("p_transaction_id" "uuid", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."add_transaction"("p_request_id" "uuid", "p_type" "text", "p_amount" numeric, "p_description" "text", "p_occurred_at" timestamp with time zone DEFAULT "now"(), "p_paid_by" "uuid" DEFAULT NULL::"uuid", "p_split_percent" numeric DEFAULT NULL::numeric, "p_is_emergency" boolean DEFAULT false, "p_emergency_reason" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  v_payer uuid := case when p_type = 'expense' then coalesce(p_paid_by, auth.uid()) end;
  v_id uuid;
begin
  -- repeated submission returns the first result
  select id into v_id from public.approval_requests
  where wallet_id = v_wallet and requested_by = auth.uid() and request_id = p_request_id;
  if found then return jsonb_build_object('status', 'pending', 'id', v_id); end if;
  select id into v_id from public.transactions
  where wallet_id = v_wallet and created_by = auth.uid() and request_id = p_request_id;
  if found then return jsonb_build_object('status', 'recorded', 'id', v_id); end if;

  if p_type is null or p_type not in ('income', 'expense') then
    raise exception 'Invalid type';
  end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a positive amount with at most 2 decimals';
  end if;
  if p_type = 'income' and (p_is_emergency or p_split_percent is not null) then
    raise exception 'Income cannot be split or marked emergency';
  end if;
  if p_is_emergency and coalesce(trim(p_emergency_reason), '') = '' then
    raise exception 'Emergency reason is required';
  end if;

  if p_type = 'expense' and not p_is_emergency and p_amount >
     (select approval_threshold from public.wallet_settings where wallet_id = v_wallet)
  then
    insert into public.approval_requests (wallet_id, requested_by, paid_by, amount,
      description, occurred_at, creator_percent, request_id)
    values (v_wallet, auth.uid(), v_payer, p_amount, trim(p_description),
      coalesce(p_occurred_at, now()), p_split_percent, p_request_id)
    returning id into v_id;
    perform private.notify_partner(v_wallet, 'approval_request',
      'Approval needed', trim(p_description) || ': ' || p_amount);
    return jsonb_build_object('status', 'pending', 'id', v_id);
  end if;

  insert into public.transactions (wallet_id, type, amount, description, occurred_at,
    created_by, paid_by, is_emergency, emergency_reason, request_id)
  values (v_wallet, p_type, p_amount, trim(p_description),
    coalesce(p_occurred_at, now()), auth.uid(), v_payer, p_is_emergency,
    case when p_is_emergency then trim(p_emergency_reason) end, p_request_id)
  returning id into v_id;
  perform private.set_split(v_id, p_split_percent);

  if p_is_emergency then
    perform private.notify_partner(v_wallet, 'emergency',
      'Emergency expense', trim(p_description) || ': ' || p_amount);
  end if;
  return jsonb_build_object('status', 'recorded', 'id', v_id);
end $$;


ALTER FUNCTION "public"."add_transaction"("p_request_id" "uuid", "p_type" "text", "p_amount" numeric, "p_description" "text", "p_occurred_at" timestamp with time zone, "p_paid_by" "uuid", "p_split_percent" numeric, "p_is_emergency" boolean, "p_emergency_reason" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."calendar_days"("p_month" "date") RETURNS TABLE("day" "date", "income" numeric, "expense" numeric, "entries" bigint)
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  select (occurred_at at time zone 'Asia/Kolkata')::date,
    coalesce(sum(amount) filter (where type = 'income'), 0),
    coalesce(sum(amount) filter (where type = 'expense'), 0),
    count(*)
  from public.transactions
  where deleted_at is null
    and occurred_at >= date_trunc('month', p_month::timestamp) at time zone 'Asia/Kolkata'
    and occurred_at < (date_trunc('month', p_month::timestamp) + interval '1 month')
      at time zone 'Asia/Kolkata'
  group by 1 order by 1;
$$;


ALTER FUNCTION "public"."calendar_days"("p_month" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_pending_wallet"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  wallet uuid := private.my_pending_wallet();
begin
  update public.invitations set revoked_at = now()
  where wallet_id = wallet and used_at is null and revoked_at is null;
  update public.wallet_members set left_at = now() where wallet_id = wallet;
  update public.couple_wallets
  set status = 'inactive', deactivated_at = now() where id = wallet;
end $$;


ALTER FUNCTION "public"."cancel_pending_wallet"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_recurring"("p_type" "text", "p_amount" numeric, "p_description" "text", "p_frequency" "text", "p_start_date" "date", "p_paid_by" "uuid" DEFAULT NULL::"uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  v_id uuid;
begin
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a positive amount with at most 2 decimals';
  end if;
  if p_start_date is null or p_start_date < (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'Start date cannot be in the past';
  end if;
  insert into public.recurring_transactions (wallet_id, created_by, paid_by, type,
    amount, description, frequency, start_date, next_due_date)
  values (v_wallet, auth.uid(),
    case when p_type = 'expense' then coalesce(p_paid_by, auth.uid()) end,
    p_type, p_amount, trim(p_description), p_frequency, p_start_date, p_start_date)
  returning id into v_id;
  return v_id;
end $$;


ALTER FUNCTION "public"."create_recurring"("p_type" "text", "p_amount" numeric, "p_description" "text", "p_frequency" "text", "p_start_date" "date", "p_paid_by" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_wallet"() RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  wallet uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;

  insert into public.couple_wallets (created_by)
  values (auth.uid()) returning id into wallet;
  insert into public.wallet_members (wallet_id, user_id, slot)
  values (wallet, auth.uid(), 1);

  return private.issue_invitation(wallet);
exception when unique_violation then
  raise exception 'You already have a wallet';
end $$;


ALTER FUNCTION "public"."create_wallet"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."decide_approval"("p_approval_id" "uuid", "p_approve" boolean, "p_split_percent" numeric DEFAULT NULL::numeric) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  r public.approval_requests;
  v_tx uuid;
begin
  select * into r from public.approval_requests
  where id = p_approval_id and wallet_id = v_wallet for update;
  if not found then raise exception 'Request not found'; end if;
  if r.requested_by = auth.uid() then
    raise exception 'You cannot approve your own request';
  end if;
  if r.status <> 'pending' then raise exception 'Request is already closed'; end if;
  if p_approve is null then raise exception 'Choose approve or reject'; end if;

  if r.expires_at <= now() then
    update public.approval_requests set status = 'expired' where id = r.id;
    return 'expired';
  end if;

  if p_approve then
    if p_split_percent <> r.creator_percent then
      raise exception 'This expense already has a split';
    end if;
    if r.target_transaction_id is null then
      insert into public.transactions (wallet_id, type, amount, description,
        occurred_at, created_by, paid_by, request_id, created_at)
      values (v_wallet, 'expense', r.amount, r.description, r.occurred_at,
        r.requested_by, r.paid_by, r.request_id, r.created_at)
      returning id into v_tx;
    else
      update public.transactions
      set amount = r.amount, description = r.description, updated_at = now()
      where id = r.target_transaction_id and deleted_at is null
      returning id into v_tx;
      if v_tx is null then raise exception 'Transaction no longer exists'; end if;
    end if;
    perform private.set_split(v_tx, coalesce(p_split_percent, r.creator_percent));
  end if;

  update public.approval_requests
  set status = case when p_approve then 'approved' else 'rejected' end,
      transaction_id = v_tx, decided_by = auth.uid(), decided_at = now()
  where id = r.id;
  perform private.notify_partner(v_wallet, 'approval_decision',
    case when p_approve then 'Expense approved' else 'Expense rejected' end,
    r.description || ': ' || r.amount);
  return case when p_approve then 'approved' else 'rejected' end;
end $$;


ALTER FUNCTION "public"."decide_approval"("p_approval_id" "uuid", "p_approve" boolean, "p_split_percent" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."decide_deletion"("p_deletion_id" "uuid", "p_approve" boolean) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  r public.deletion_requests;
begin
  select * into r from public.deletion_requests
  where id = p_deletion_id and wallet_id = v_wallet for update;
  if not found then raise exception 'Request not found'; end if;
  if r.requested_by = auth.uid() then
    raise exception 'You cannot approve your own request';
  end if;
  if r.status <> 'pending' then raise exception 'Request is already closed'; end if;
  if p_approve is null then raise exception 'Choose approve or reject'; end if;
  if r.expires_at <= now() then
    update public.deletion_requests set status = 'expired' where id = r.id;
    return 'expired';
  end if;

  if p_approve then
    update public.transactions set deleted_at = now(), updated_at = now()
    where id = r.transaction_id;
    update public.approval_requests set status = 'expired'
    where target_transaction_id = r.transaction_id and status = 'pending';
  end if;

  update public.deletion_requests
  set status = case when p_approve then 'approved' else 'rejected' end,
      decided_by = auth.uid(), decided_at = now()
  where id = r.id;
  perform private.notify_partner(v_wallet, 'deletion_decision',
    'Deletion request', case when p_approve then 'Approved' else 'Rejected' end);
  return case when p_approve then 'approved' else 'rejected' end;
end $$;


ALTER FUNCTION "public"."decide_deletion"("p_deletion_id" "uuid", "p_approve" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."decide_occurrence"("p_occurrence_id" "uuid", "p_confirm" boolean) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  o public.recurring_occurrences;
  t public.recurring_transactions;
  v_result jsonb := '{"status":"skipped"}';
begin
  select * into o from public.recurring_occurrences
  where id = p_occurrence_id and wallet_id = v_wallet for update;
  if not found then raise exception 'Occurrence not found'; end if;
  if o.status <> 'pending' then raise exception 'Already decided'; end if;
  if p_confirm is null then raise exception 'Choose confirm or skip'; end if;

  if p_confirm then
    select * into t from public.recurring_transactions where id = o.recurring_id;
    -- goes through add_transaction so the approval limit applies
    v_result := public.add_transaction(o.id, t.type, t.amount, t.description,
      least(now(), (o.due_date + time '12:00') at time zone 'Asia/Kolkata'), t.paid_by);
  end if;

  update public.recurring_occurrences
  set status = case when p_confirm then 'confirmed' else 'skipped' end,
      transaction_id = case when v_result ->> 'status' = 'recorded'
        then (v_result ->> 'id')::uuid end,
      approval_request_id = case when v_result ->> 'status' = 'pending'
        then (v_result ->> 'id')::uuid end,
      decided_by = auth.uid(), decided_at = now()
  where id = o.id;
  return v_result;
end $$;


ALTER FUNCTION "public"."decide_occurrence"("p_occurrence_id" "uuid", "p_confirm" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."decide_threshold"("p_change_id" "uuid", "p_approve" boolean) RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  r public.setting_change_requests;
begin
  select * into r from public.setting_change_requests
  where id = p_change_id and wallet_id = v_wallet for update;
  if not found then raise exception 'Request not found'; end if;
  if r.requested_by = auth.uid() then
    raise exception 'You cannot approve your own request';
  end if;
  if r.status <> 'pending' then raise exception 'Request is already closed'; end if;
  if p_approve is null then raise exception 'Choose approve or reject'; end if;

  if p_approve then
    update public.wallet_settings
    set approval_threshold = r.new_threshold, updated_at = now()
    where wallet_id = v_wallet;
  end if;
  update public.setting_change_requests
  set status = case when p_approve then 'approved' else 'rejected' end,
      decided_by = auth.uid(), decided_at = now()
  where id = r.id;
  perform private.notify_partner(v_wallet, 'threshold_decision',
    'Approval limit request', case when p_approve then 'Approved' else 'Rejected' end);
  return case when p_approve then 'approved' else 'rejected' end;
end $$;


ALTER FUNCTION "public"."decide_threshold"("p_change_id" "uuid", "p_approve" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_comment"("p_comment_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_wallet uuid := private.my_active_wallet();
begin
  update public.transaction_comments set deleted_at = now()
  where id = p_comment_id and wallet_id = v_wallet
    and author_id = auth.uid() and deleted_at is null;
  if not found then raise exception 'Comment not found'; end if;
end $$;


ALTER FUNCTION "public"."delete_comment"("p_comment_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_comment"("p_comment_id" "uuid", "p_body" "text") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_wallet uuid := private.my_active_wallet();
begin
  update public.transaction_comments set body = trim(p_body), updated_at = now()
  where id = p_comment_id and wallet_id = v_wallet
    and author_id = auth.uid() and deleted_at is null;
  if not found then raise exception 'Comment not found'; end if;
end $$;


ALTER FUNCTION "public"."edit_comment"("p_comment_id" "uuid", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."edit_transaction"("p_transaction_id" "uuid", "p_request_id" "uuid", "p_amount" numeric, "p_description" "text", "p_split_percent" numeric DEFAULT NULL::numeric) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  t public.transactions;
  v_id uuid;
begin
  select id into v_id from public.approval_requests
  where wallet_id = v_wallet and requested_by = auth.uid() and request_id = p_request_id;
  if found then return jsonb_build_object('status', 'pending', 'id', v_id); end if;

  select * into t from public.transactions
  where id = p_transaction_id and wallet_id = v_wallet and deleted_at is null
  for update;
  if not found then raise exception 'Transaction not found'; end if;
  if t.created_by <> auth.uid() then raise exception 'Only the creator can edit'; end if;
  if clock_timestamp() > t.created_at + interval '60 seconds' then
    raise exception 'Editing time is over';
  end if;
  if p_amount is null or p_amount <= 0 or p_amount <> round(p_amount, 2) then
    raise exception 'Enter a positive amount with at most 2 decimals';
  end if;

  -- a newer edit replaces any pending one
  update public.approval_requests set status = 'expired'
  where target_transaction_id = t.id and status = 'pending';

  if t.type = 'expense' and not t.is_emergency and p_amount <> t.amount and p_amount >
     (select approval_threshold from public.wallet_settings where wallet_id = v_wallet)
  then
    insert into public.approval_requests (wallet_id, requested_by, paid_by, amount,
      description, occurred_at, creator_percent, request_id, target_transaction_id)
    values (v_wallet, auth.uid(), t.paid_by, p_amount, trim(p_description),
      t.occurred_at, p_split_percent, p_request_id, t.id)
    returning id into v_id;
    perform private.notify_partner(v_wallet, 'approval_request',
      'Edit needs approval', trim(p_description) || ': ' || p_amount);
    return jsonb_build_object('status', 'pending', 'id', v_id);
  end if;

  update public.transactions
  set amount = p_amount, description = trim(p_description), updated_at = now()
  where id = t.id;
  perform private.set_split(t.id, p_split_percent);
  return jsonb_build_object('status', 'recorded', 'id', t.id);
end $$;


ALTER FUNCTION "public"."edit_transaction"("p_transaction_id" "uuid", "p_request_id" "uuid", "p_amount" numeric, "p_description" "text", "p_split_percent" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."generate_due_occurrences"() RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  r public.recurring_transactions;
  d date;
  n int := 0;
begin
  for r in select * from public.recurring_transactions
    where wallet_id = v_wallet and active and next_due_date <= v_today for update
  loop
    d := r.next_due_date;
    while d <= v_today loop
      insert into public.recurring_occurrences (wallet_id, recurring_id, due_date)
      values (v_wallet, r.id, d) on conflict (recurring_id, due_date) do nothing;
      n := n + 1;
      d := private.due_on_or_after(r.start_date, r.frequency, d + 1);
    end loop;
    update public.recurring_transactions set next_due_date = d where id = r.id;
  end loop;
  return n;
end $$;


ALTER FUNCTION "public"."generate_due_occurrences"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."join_wallet"("invite_code" "text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  hashed bytea := sha256(convert_to(upper(trim(invite_code)), 'UTF8'));
  wallet uuid;
  invite public.invitations;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;

  select wallet_id into wallet from public.invitations where code_hash = hashed;
  -- lock the wallet first so join and cancel cannot overlap
  perform 1 from public.couple_wallets
  where id = wallet and status = 'pending' for update;
  if not found then raise exception 'Invalid or expired code'; end if;

  select * into invite from public.invitations
  where code_hash = hashed for update;
  if invite.used_at is not null or invite.revoked_at is not null
     or invite.expires_at <= now() then
    raise exception 'Invalid or expired code';
  end if;
  if invite.created_by = auth.uid() then
    raise exception 'You cannot join your own wallet';
  end if;

  insert into public.wallet_members (wallet_id, user_id, slot)
  values (wallet, auth.uid(), 2);
  update public.couple_wallets
  set status = 'active', activated_at = now() where id = wallet;
  update public.invitations
  set used_at = now(), used_by = auth.uid() where id = invite.id;
  return wallet;
exception when unique_violation then
  raise exception 'Leave your current wallet before joining another';
end $$;


ALTER FUNCTION "public"."join_wallet"("invite_code" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."monthly_report"("p_month" "date") RETURNS "jsonb"
    LANGUAGE "sql" STABLE
    SET "search_path" TO ''
    AS $$
  with tx as (
    select * from public.transactions
    where deleted_at is null
      and occurred_at >= date_trunc('month', p_month::timestamp) at time zone 'Asia/Kolkata'
      and occurred_at < (date_trunc('month', p_month::timestamp) + interval '1 month')
        at time zone 'Asia/Kolkata'
  ), share as (
    select coalesce(s.user_id, t.paid_by) as user_id,
           coalesce(s.share_amount, t.amount) as amount
    from tx t left join public.transaction_splits s on s.transaction_id = t.id
    where t.type = 'expense'
  )
  select jsonb_build_object(
    'income', coalesce(sum(amount) filter (where type = 'income'), 0),
    'expense', coalesce(sum(amount) filter (where type = 'expense'), 0),
    'balance', coalesce(sum(case type when 'income' then amount else -amount end), 0),
    'members', (select coalesce(jsonb_agg(jsonb_build_object(
        'user_id', m.user_id,
        'paid', (select coalesce(sum(amount), 0) from tx where paid_by = m.user_id),
        'share', (select coalesce(sum(amount), 0) from share where user_id = m.user_id))
        order by m.slot), '[]')
      from public.wallet_members m where m.left_at is null))
  from tx;
$$;


ALTER FUNCTION "public"."monthly_report"("p_month" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."new_invitation_code"() RETURNS "text"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  return private.issue_invitation(private.my_pending_wallet());
end $$;


ALTER FUNCTION "public"."new_invitation_code"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."propose_threshold"("p_new" numeric) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  v_id uuid;
begin
  if p_new is null or p_new < 0 or p_new <> round(p_new, 2) then
    raise exception 'Enter a valid amount';
  end if;
  insert into public.setting_change_requests
    (wallet_id, requested_by, old_threshold, new_threshold)
  select v_wallet, auth.uid(), approval_threshold, p_new
  from public.wallet_settings where wallet_id = v_wallet
  returning id into v_id;
  perform private.notify_partner(v_wallet, 'threshold_request',
    'New approval limit proposed', p_new::text);
  return v_id;
exception when unique_violation then
  raise exception 'A change is already waiting for a decision';
end $$;


ALTER FUNCTION "public"."propose_threshold"("p_new" numeric) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."request_deletion"("p_transaction_id" "uuid") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
  t public.transactions;
  v_id uuid;
begin
  select * into t from public.transactions
  where id = p_transaction_id and wallet_id = v_wallet and deleted_at is null;
  if not found then raise exception 'Transaction not found'; end if;

  update public.deletion_requests set status = 'expired'
  where transaction_id = t.id and status = 'pending' and expires_at <= now();

  select id into v_id from public.deletion_requests
  where transaction_id = t.id and status = 'pending';
  if found then return v_id; end if;

  insert into public.deletion_requests (wallet_id, transaction_id, requested_by)
  values (v_wallet, t.id, auth.uid()) returning id into v_id;
  perform private.notify_partner(v_wallet, 'deletion_request',
    'Deletion requested', t.description || ': ' || t.amount);
  return v_id;
end $$;


ALTER FUNCTION "public"."request_deletion"("p_transaction_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rls_auto_enable"() RETURNS "event_trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog', 'pg_temp'
    AS $$
DECLARE
  cmd record;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        EXECUTE format('alter table if exists %s enable row level security', cmd.object_identity);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
          RAISE;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION "public"."rls_auto_enable"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_recurring_active"("p_id" "uuid", "p_active" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
begin
  update public.recurring_transactions
  set active = p_active,
      -- resuming does not create a backlog for the paused period
      next_due_date = case when p_active and not active then private.due_on_or_after(
        start_date, frequency, greatest(next_due_date, (now() at time zone 'Asia/Kolkata')::date))
        else next_due_date end
  where id = p_id and wallet_id = v_wallet;
  if not found then raise exception 'Recurring entry not found'; end if;
end $$;


ALTER FUNCTION "public"."set_recurring_active"("p_id" "uuid", "p_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."unpair_wallet"() RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_wallet uuid := private.my_active_wallet();
begin
  update public.approval_requests set status = 'expired'
  where wallet_id = v_wallet and status = 'pending';
  update public.deletion_requests set status = 'expired'
  where wallet_id = v_wallet and status = 'pending';
  update public.recurring_transactions set active = false where wallet_id = v_wallet;
  -- must run before members are marked as left
  perform private.notify_partner(v_wallet, 'unpaired', 'Wallet unpaired',
    'Your partner ended the shared wallet');
  update public.wallet_members set left_at = now()
  where wallet_id = v_wallet and left_at is null;
  update public.couple_wallets
  set status = 'inactive', deactivated_at = now() where id = v_wallet;
end $$;


ALTER FUNCTION "public"."unpair_wallet"() OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."approval_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "requested_by" "uuid" NOT NULL,
    "paid_by" "uuid" NOT NULL,
    "amount" numeric(12,2) NOT NULL,
    "description" "text" NOT NULL,
    "occurred_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "creator_percent" numeric(5,2),
    "request_id" "uuid" NOT NULL,
    "target_transaction_id" "uuid",
    "transaction_id" "uuid",
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "expires_at" timestamp with time zone DEFAULT ("now"() + '24:00:00'::interval) NOT NULL,
    "decided_by" "uuid",
    "decided_at" timestamp with time zone,
    CONSTRAINT "approval_requests_amount_check" CHECK ((("amount" > (0)::numeric) AND ("amount" <> 'NaN'::numeric))),
    CONSTRAINT "approval_requests_check" CHECK (("decided_by" <> "requested_by")),
    CONSTRAINT "approval_requests_check1" CHECK ((("status" = ANY (ARRAY['approved'::"text", 'rejected'::"text"])) = ("decided_by" IS NOT NULL))),
    CONSTRAINT "approval_requests_check2" CHECK ((("decided_by" IS NULL) = ("decided_at" IS NULL))),
    CONSTRAINT "approval_requests_check3" CHECK ((("status" = 'approved'::"text") = ("transaction_id" IS NOT NULL))),
    CONSTRAINT "approval_requests_creator_percent_check" CHECK ((("creator_percent" >= (0)::numeric) AND ("creator_percent" <= (100)::numeric))),
    CONSTRAINT "approval_requests_description_check" CHECK ((("char_length"(TRIM(BOTH FROM "description")) >= 1) AND ("char_length"(TRIM(BOTH FROM "description")) <= 200))),
    CONSTRAINT "approval_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'expired'::"text"])))
);


ALTER TABLE "public"."approval_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."couple_wallets" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "activated_at" timestamp with time zone,
    "deactivated_at" timestamp with time zone,
    CONSTRAINT "couple_wallets_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'active'::"text", 'inactive'::"text"])))
);


ALTER TABLE "public"."couple_wallets" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."deletion_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "transaction_id" "uuid" NOT NULL,
    "requested_by" "uuid" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "expires_at" timestamp with time zone DEFAULT ("now"() + '24:00:00'::interval) NOT NULL,
    "decided_by" "uuid",
    "decided_at" timestamp with time zone,
    CONSTRAINT "deletion_requests_check" CHECK (("decided_by" <> "requested_by")),
    CONSTRAINT "deletion_requests_check1" CHECK ((("status" = ANY (ARRAY['approved'::"text", 'rejected'::"text"])) = ("decided_by" IS NOT NULL))),
    CONSTRAINT "deletion_requests_check2" CHECK ((("decided_by" IS NULL) = ("decided_at" IS NULL))),
    CONSTRAINT "deletion_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text", 'expired'::"text"])))
);


ALTER TABLE "public"."deletion_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."device_tokens" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "token" "text" NOT NULL,
    "platform" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "last_seen_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "device_tokens_platform_check" CHECK (("platform" = ANY (ARRAY['android'::"text", 'web'::"text"])))
);


ALTER TABLE "public"."device_tokens" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."invitations" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "code_hash" "bytea" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "expires_at" timestamp with time zone NOT NULL,
    "revoked_at" timestamp with time zone,
    "used_at" timestamp with time zone,
    "used_by" "uuid",
    CONSTRAINT "invitations_check" CHECK (("expires_at" > "created_at")),
    CONSTRAINT "invitations_check1" CHECK ((("used_at" IS NULL) = ("used_by" IS NULL))),
    CONSTRAINT "invitations_check2" CHECK (("used_by" <> "created_by")),
    CONSTRAINT "invitations_code_hash_check" CHECK (("octet_length"("code_hash") = 32))
);


ALTER TABLE "public"."invitations" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."notification_outbox" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "notification_id" "uuid" NOT NULL,
    "channel" "text" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "attempts" integer DEFAULT 0 NOT NULL,
    "next_attempt_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "last_error" "text",
    "sent_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "notification_outbox_attempts_check" CHECK (("attempts" >= 0)),
    CONSTRAINT "notification_outbox_channel_check" CHECK (("channel" = ANY (ARRAY['push'::"text", 'email'::"text"]))),
    CONSTRAINT "notification_outbox_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'processing'::"text", 'sent'::"text", 'failed'::"text"])))
);


ALTER TABLE "public"."notification_outbox" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."notifications" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "recipient_id" "uuid" NOT NULL,
    "type" "text" NOT NULL,
    "title" "text" NOT NULL,
    "body" "text" NOT NULL,
    "data" "jsonb" DEFAULT '{}'::"jsonb" NOT NULL,
    "important" boolean DEFAULT false NOT NULL,
    "read_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."notifications" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."recurring_occurrences" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "recurring_id" "uuid" NOT NULL,
    "due_date" "date" NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "transaction_id" "uuid",
    "approval_request_id" "uuid",
    "decided_by" "uuid",
    "decided_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "recurring_occurrences_check" CHECK ((("status" = 'pending'::"text") = ("decided_by" IS NULL))),
    CONSTRAINT "recurring_occurrences_check1" CHECK ((("decided_by" IS NULL) = ("decided_at" IS NULL))),
    CONSTRAINT "recurring_occurrences_check2" CHECK (("num_nonnulls"("transaction_id", "approval_request_id") =
CASE
    WHEN ("status" = 'confirmed'::"text") THEN 1
    ELSE 0
END)),
    CONSTRAINT "recurring_occurrences_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'confirmed'::"text", 'skipped'::"text"])))
);


ALTER TABLE "public"."recurring_occurrences" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."recurring_transactions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "created_by" "uuid" NOT NULL,
    "paid_by" "uuid",
    "type" "text" NOT NULL,
    "amount" numeric(12,2) NOT NULL,
    "description" "text" NOT NULL,
    "frequency" "text" NOT NULL,
    "start_date" "date" NOT NULL,
    "next_due_date" "date" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "recurring_transactions_amount_check" CHECK ((("amount" > (0)::numeric) AND ("amount" <> 'NaN'::numeric))),
    CONSTRAINT "recurring_transactions_check" CHECK (("next_due_date" >= "start_date")),
    CONSTRAINT "recurring_transactions_check1" CHECK ((("type" = 'expense'::"text") = ("paid_by" IS NOT NULL))),
    CONSTRAINT "recurring_transactions_description_check" CHECK ((("char_length"(TRIM(BOTH FROM "description")) >= 1) AND ("char_length"(TRIM(BOTH FROM "description")) <= 200))),
    CONSTRAINT "recurring_transactions_frequency_check" CHECK (("frequency" = ANY (ARRAY['daily'::"text", 'weekly'::"text", 'monthly'::"text", 'yearly'::"text"]))),
    CONSTRAINT "recurring_transactions_type_check" CHECK (("type" = ANY (ARRAY['income'::"text", 'expense'::"text"])))
);


ALTER TABLE "public"."recurring_transactions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."setting_change_requests" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "requested_by" "uuid" NOT NULL,
    "old_threshold" numeric(12,2) NOT NULL,
    "new_threshold" numeric(12,2) NOT NULL,
    "status" "text" DEFAULT 'pending'::"text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "decided_by" "uuid",
    "decided_at" timestamp with time zone,
    CONSTRAINT "setting_change_requests_check" CHECK (("decided_by" <> "requested_by")),
    CONSTRAINT "setting_change_requests_check1" CHECK ((("status" = 'pending'::"text") = ("decided_by" IS NULL))),
    CONSTRAINT "setting_change_requests_check2" CHECK ((("decided_by" IS NULL) = ("decided_at" IS NULL))),
    CONSTRAINT "setting_change_requests_new_threshold_check" CHECK ((("new_threshold" >= (0)::numeric) AND ("new_threshold" <> 'NaN'::numeric))),
    CONSTRAINT "setting_change_requests_status_check" CHECK (("status" = ANY (ARRAY['pending'::"text", 'approved'::"text", 'rejected'::"text"])))
);


ALTER TABLE "public"."setting_change_requests" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."transaction_audit_logs" (
    "id" bigint NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "transaction_id" "uuid" NOT NULL,
    "actor_id" "uuid" NOT NULL,
    "action" "text" NOT NULL,
    "old_data" "jsonb",
    "new_data" "jsonb",
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "transaction_audit_logs_action_check" CHECK (("action" = ANY (ARRAY['created'::"text", 'edited'::"text", 'split'::"text", 'deleted'::"text"])))
);


ALTER TABLE "public"."transaction_audit_logs" OWNER TO "postgres";


ALTER TABLE "public"."transaction_audit_logs" ALTER COLUMN "id" ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME "public"."transaction_audit_logs_id_seq"
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);



CREATE TABLE IF NOT EXISTS "public"."transaction_comments" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "transaction_id" "uuid" NOT NULL,
    "author_id" "uuid" NOT NULL,
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deleted_at" timestamp with time zone,
    CONSTRAINT "transaction_comments_body_check" CHECK ((("char_length"(TRIM(BOTH FROM "body")) >= 1) AND ("char_length"(TRIM(BOTH FROM "body")) <= 1000)))
);


ALTER TABLE "public"."transaction_comments" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."transaction_splits" (
    "transaction_id" "uuid" NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "percentage" numeric(5,2) NOT NULL,
    "share_amount" numeric(12,2) NOT NULL,
    CONSTRAINT "transaction_splits_percentage_check" CHECK ((("percentage" >= (0)::numeric) AND ("percentage" <= (100)::numeric))),
    CONSTRAINT "transaction_splits_share_amount_check" CHECK ((("share_amount" >= (0)::numeric) AND ("share_amount" <> 'NaN'::numeric)))
);


ALTER TABLE "public"."transaction_splits" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."transactions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "wallet_id" "uuid" NOT NULL,
    "type" "text" NOT NULL,
    "amount" numeric(12,2) NOT NULL,
    "description" "text" NOT NULL,
    "occurred_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "created_by" "uuid" NOT NULL,
    "paid_by" "uuid",
    "is_emergency" boolean DEFAULT false NOT NULL,
    "emergency_reason" "text",
    "request_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "deleted_at" timestamp with time zone,
    CONSTRAINT "transactions_amount_check" CHECK ((("amount" > (0)::numeric) AND ("amount" <> 'NaN'::numeric))),
    CONSTRAINT "transactions_check" CHECK ((("type" = 'expense'::"text") = ("paid_by" IS NOT NULL))),
    CONSTRAINT "transactions_check1" CHECK (("is_emergency" = ("emergency_reason" IS NOT NULL))),
    CONSTRAINT "transactions_check2" CHECK (((NOT "is_emergency") OR ("type" = 'expense'::"text"))),
    CONSTRAINT "transactions_description_check" CHECK ((("char_length"(TRIM(BOTH FROM "description")) >= 1) AND ("char_length"(TRIM(BOTH FROM "description")) <= 200))),
    CONSTRAINT "transactions_emergency_reason_check" CHECK (("char_length"(TRIM(BOTH FROM "emergency_reason")) > 0)),
    CONSTRAINT "transactions_type_check" CHECK (("type" = ANY (ARRAY['income'::"text", 'expense'::"text"])))
);


ALTER TABLE "public"."transactions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."users" (
    "id" "uuid" NOT NULL,
    "display_name" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "users_display_name_check" CHECK ((("char_length"("display_name") >= 1) AND ("char_length"("display_name") <= 50)))
);


ALTER TABLE "public"."users" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."wallet_members" (
    "wallet_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "slot" smallint NOT NULL,
    "joined_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "left_at" timestamp with time zone,
    CONSTRAINT "wallet_members_slot_check" CHECK (("slot" = ANY (ARRAY[1, 2])))
);


ALTER TABLE "public"."wallet_members" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."wallet_settings" (
    "wallet_id" "uuid" NOT NULL,
    "approval_threshold" numeric(12,2) DEFAULT 100 NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "wallet_settings_approval_threshold_check" CHECK ((("approval_threshold" >= (0)::numeric) AND ("approval_threshold" <> 'NaN'::numeric)))
);


ALTER TABLE "public"."wallet_settings" OWNER TO "postgres";


ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_id_key" UNIQUE ("wallet_id", "id");



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_requested_by_request_id_key" UNIQUE ("wallet_id", "requested_by", "request_id");



ALTER TABLE ONLY "public"."couple_wallets"
    ADD CONSTRAINT "couple_wallets_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."deletion_requests"
    ADD CONSTRAINT "deletion_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_token_key" UNIQUE ("token");



ALTER TABLE ONLY "public"."invitations"
    ADD CONSTRAINT "invitations_code_hash_key" UNIQUE ("code_hash");



ALTER TABLE ONLY "public"."invitations"
    ADD CONSTRAINT "invitations_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."notification_outbox"
    ADD CONSTRAINT "notification_outbox_notification_id_channel_key" UNIQUE ("notification_id", "channel");



ALTER TABLE ONLY "public"."notification_outbox"
    ADD CONSTRAINT "notification_outbox_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."recurring_occurrences"
    ADD CONSTRAINT "recurring_occurrences_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."recurring_occurrences"
    ADD CONSTRAINT "recurring_occurrences_recurring_id_due_date_key" UNIQUE ("recurring_id", "due_date");



ALTER TABLE ONLY "public"."recurring_transactions"
    ADD CONSTRAINT "recurring_transactions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."recurring_transactions"
    ADD CONSTRAINT "recurring_transactions_wallet_id_id_key" UNIQUE ("wallet_id", "id");



ALTER TABLE ONLY "public"."setting_change_requests"
    ADD CONSTRAINT "setting_change_requests_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."transaction_audit_logs"
    ADD CONSTRAINT "transaction_audit_logs_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."transaction_comments"
    ADD CONSTRAINT "transaction_comments_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."transaction_splits"
    ADD CONSTRAINT "transaction_splits_pkey" PRIMARY KEY ("transaction_id", "user_id");



ALTER TABLE ONLY "public"."transactions"
    ADD CONSTRAINT "transactions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."transactions"
    ADD CONSTRAINT "transactions_wallet_id_created_by_request_id_key" UNIQUE ("wallet_id", "created_by", "request_id");



ALTER TABLE ONLY "public"."transactions"
    ADD CONSTRAINT "transactions_wallet_id_id_key" UNIQUE ("wallet_id", "id");



ALTER TABLE ONLY "public"."users"
    ADD CONSTRAINT "users_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."wallet_members"
    ADD CONSTRAINT "wallet_members_pkey" PRIMARY KEY ("wallet_id", "user_id");



ALTER TABLE ONLY "public"."wallet_members"
    ADD CONSTRAINT "wallet_members_wallet_id_slot_key" UNIQUE ("wallet_id", "slot");



ALTER TABLE ONLY "public"."wallet_settings"
    ADD CONSTRAINT "wallet_settings_pkey" PRIMARY KEY ("wallet_id");



CREATE INDEX "approvals_by_status" ON "public"."approval_requests" USING "btree" ("wallet_id", "status");



CREATE INDEX "audit_by_transaction" ON "public"."transaction_audit_logs" USING "btree" ("transaction_id");



CREATE INDEX "comments_by_transaction" ON "public"."transaction_comments" USING "btree" ("transaction_id", "created_at");



CREATE UNIQUE INDEX "invitations_one_open" ON "public"."invitations" USING "btree" ("wallet_id") WHERE (("used_at" IS NULL) AND ("revoked_at" IS NULL));



CREATE INDEX "notifications_by_user" ON "public"."notifications" USING "btree" ("recipient_id", "created_at" DESC);



CREATE UNIQUE INDEX "one_pending_deletion" ON "public"."deletion_requests" USING "btree" ("transaction_id") WHERE ("status" = 'pending'::"text");



CREATE UNIQUE INDEX "one_pending_edit" ON "public"."approval_requests" USING "btree" ("target_transaction_id") WHERE ("status" = 'pending'::"text");



CREATE UNIQUE INDEX "one_pending_setting" ON "public"."setting_change_requests" USING "btree" ("wallet_id") WHERE ("status" = 'pending'::"text");



CREATE INDEX "outbox_due" ON "public"."notification_outbox" USING "btree" ("next_attempt_at") WHERE ("status" = 'pending'::"text");



CREATE INDEX "recurring_due" ON "public"."recurring_transactions" USING "btree" ("next_due_date") WHERE "active";



CREATE INDEX "tokens_by_user" ON "public"."device_tokens" USING "btree" ("user_id");



CREATE INDEX "transactions_by_date" ON "public"."transactions" USING "btree" ("wallet_id", "occurred_at" DESC) WHERE ("deleted_at" IS NULL);



CREATE UNIQUE INDEX "wallet_members_one_active" ON "public"."wallet_members" USING "btree" ("user_id") WHERE ("left_at" IS NULL);



CREATE OR REPLACE TRIGGER "audit_is_permanent" BEFORE DELETE OR UPDATE ON "public"."transaction_audit_logs" FOR EACH ROW EXECUTE FUNCTION "private"."block_change"();



CREATE OR REPLACE TRIGGER "on_wallet_created" AFTER INSERT ON "public"."couple_wallets" FOR EACH ROW EXECUTE FUNCTION "private"."create_wallet_settings"();



CREATE OR REPLACE TRIGGER "transaction_audit" AFTER INSERT OR UPDATE ON "public"."transactions" FOR EACH ROW EXECUTE FUNCTION "private"."log_transaction"();



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_decided_by_fkey" FOREIGN KEY ("wallet_id", "decided_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_paid_by_fkey" FOREIGN KEY ("wallet_id", "paid_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_requested_by_fkey" FOREIGN KEY ("wallet_id", "requested_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_target_transaction_id_fkey" FOREIGN KEY ("wallet_id", "target_transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."approval_requests"
    ADD CONSTRAINT "approval_requests_wallet_id_transaction_id_fkey" FOREIGN KEY ("wallet_id", "transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."couple_wallets"
    ADD CONSTRAINT "couple_wallets_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."users"("id");



ALTER TABLE ONLY "public"."deletion_requests"
    ADD CONSTRAINT "deletion_requests_wallet_id_decided_by_fkey" FOREIGN KEY ("wallet_id", "decided_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."deletion_requests"
    ADD CONSTRAINT "deletion_requests_wallet_id_requested_by_fkey" FOREIGN KEY ("wallet_id", "requested_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."deletion_requests"
    ADD CONSTRAINT "deletion_requests_wallet_id_transaction_id_fkey" FOREIGN KEY ("wallet_id", "transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."device_tokens"
    ADD CONSTRAINT "device_tokens_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."users"("id");



ALTER TABLE ONLY "public"."invitations"
    ADD CONSTRAINT "invitations_created_by_fkey" FOREIGN KEY ("created_by") REFERENCES "public"."users"("id");



ALTER TABLE ONLY "public"."invitations"
    ADD CONSTRAINT "invitations_used_by_fkey" FOREIGN KEY ("used_by") REFERENCES "public"."users"("id");



ALTER TABLE ONLY "public"."invitations"
    ADD CONSTRAINT "invitations_wallet_id_fkey" FOREIGN KEY ("wallet_id") REFERENCES "public"."couple_wallets"("id");



ALTER TABLE ONLY "public"."notification_outbox"
    ADD CONSTRAINT "notification_outbox_notification_id_fkey" FOREIGN KEY ("notification_id") REFERENCES "public"."notifications"("id");



ALTER TABLE ONLY "public"."notifications"
    ADD CONSTRAINT "notifications_wallet_id_recipient_id_fkey" FOREIGN KEY ("wallet_id", "recipient_id") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."recurring_occurrences"
    ADD CONSTRAINT "recurring_occurrences_wallet_id_approval_request_id_fkey" FOREIGN KEY ("wallet_id", "approval_request_id") REFERENCES "public"."approval_requests"("wallet_id", "id");



ALTER TABLE ONLY "public"."recurring_occurrences"
    ADD CONSTRAINT "recurring_occurrences_wallet_id_decided_by_fkey" FOREIGN KEY ("wallet_id", "decided_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."recurring_occurrences"
    ADD CONSTRAINT "recurring_occurrences_wallet_id_recurring_id_fkey" FOREIGN KEY ("wallet_id", "recurring_id") REFERENCES "public"."recurring_transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."recurring_occurrences"
    ADD CONSTRAINT "recurring_occurrences_wallet_id_transaction_id_fkey" FOREIGN KEY ("wallet_id", "transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."recurring_transactions"
    ADD CONSTRAINT "recurring_transactions_wallet_id_created_by_fkey" FOREIGN KEY ("wallet_id", "created_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."recurring_transactions"
    ADD CONSTRAINT "recurring_transactions_wallet_id_paid_by_fkey" FOREIGN KEY ("wallet_id", "paid_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."setting_change_requests"
    ADD CONSTRAINT "setting_change_requests_wallet_id_decided_by_fkey" FOREIGN KEY ("wallet_id", "decided_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."setting_change_requests"
    ADD CONSTRAINT "setting_change_requests_wallet_id_requested_by_fkey" FOREIGN KEY ("wallet_id", "requested_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."transaction_audit_logs"
    ADD CONSTRAINT "transaction_audit_logs_actor_id_fkey" FOREIGN KEY ("actor_id") REFERENCES "public"."users"("id");



ALTER TABLE ONLY "public"."transaction_audit_logs"
    ADD CONSTRAINT "transaction_audit_logs_wallet_id_transaction_id_fkey" FOREIGN KEY ("wallet_id", "transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."transaction_comments"
    ADD CONSTRAINT "transaction_comments_wallet_id_author_id_fkey" FOREIGN KEY ("wallet_id", "author_id") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."transaction_comments"
    ADD CONSTRAINT "transaction_comments_wallet_id_transaction_id_fkey" FOREIGN KEY ("wallet_id", "transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."transaction_splits"
    ADD CONSTRAINT "transaction_splits_wallet_id_transaction_id_fkey" FOREIGN KEY ("wallet_id", "transaction_id") REFERENCES "public"."transactions"("wallet_id", "id");



ALTER TABLE ONLY "public"."transaction_splits"
    ADD CONSTRAINT "transaction_splits_wallet_id_user_id_fkey" FOREIGN KEY ("wallet_id", "user_id") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."transactions"
    ADD CONSTRAINT "transactions_wallet_id_created_by_fkey" FOREIGN KEY ("wallet_id", "created_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."transactions"
    ADD CONSTRAINT "transactions_wallet_id_paid_by_fkey" FOREIGN KEY ("wallet_id", "paid_by") REFERENCES "public"."wallet_members"("wallet_id", "user_id");



ALTER TABLE ONLY "public"."users"
    ADD CONSTRAINT "users_id_fkey" FOREIGN KEY ("id") REFERENCES "auth"."users"("id");



ALTER TABLE ONLY "public"."wallet_members"
    ADD CONSTRAINT "wallet_members_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "public"."users"("id");



ALTER TABLE ONLY "public"."wallet_members"
    ADD CONSTRAINT "wallet_members_wallet_id_fkey" FOREIGN KEY ("wallet_id") REFERENCES "public"."couple_wallets"("id");



ALTER TABLE ONLY "public"."wallet_settings"
    ADD CONSTRAINT "wallet_settings_wallet_id_fkey" FOREIGN KEY ("wallet_id") REFERENCES "public"."couple_wallets"("id");



ALTER TABLE "public"."approval_requests" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "comments_read" ON "public"."transaction_comments" FOR SELECT TO "authenticated" USING ((("deleted_at" IS NULL) AND "private"."is_wallet_member"("wallet_id")));



ALTER TABLE "public"."couple_wallets" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."deletion_requests" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."device_tokens" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."invitations" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "members_read" ON "public"."approval_requests" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."deletion_requests" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."recurring_occurrences" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."recurring_transactions" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."setting_change_requests" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."transaction_audit_logs" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."transaction_splits" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."transactions" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_read" ON "public"."wallet_settings" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



CREATE POLICY "members_select" ON "public"."wallet_members" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("wallet_id"));



ALTER TABLE "public"."notification_outbox" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."notifications" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "notifications_mark" ON "public"."notifications" FOR UPDATE TO "authenticated" USING (("recipient_id" = ( SELECT "auth"."uid"() AS "uid"))) WITH CHECK (("recipient_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "notifications_read" ON "public"."notifications" FOR SELECT TO "authenticated" USING ((("recipient_id" = ( SELECT "auth"."uid"() AS "uid")) AND (("type" = 'unpaired'::"text") OR "private"."is_wallet_member"("wallet_id"))));



ALTER TABLE "public"."recurring_occurrences" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."recurring_transactions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."setting_change_requests" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "tokens_delete" ON "public"."device_tokens" FOR DELETE TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



CREATE POLICY "tokens_read" ON "public"."device_tokens" FOR SELECT TO "authenticated" USING (("user_id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."transaction_audit_logs" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."transaction_comments" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."transaction_splits" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."transactions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."users" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "users_select" ON "public"."users" FOR SELECT TO "authenticated" USING ((("id" = ( SELECT "auth"."uid"() AS "uid")) OR "private"."shares_wallet"("id")));



CREATE POLICY "users_update" ON "public"."users" FOR UPDATE TO "authenticated" USING (("id" = ( SELECT "auth"."uid"() AS "uid"))) WITH CHECK (("id" = ( SELECT "auth"."uid"() AS "uid")));



ALTER TABLE "public"."wallet_members" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."wallet_settings" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "wallets_select" ON "public"."couple_wallets" FOR SELECT TO "authenticated" USING ("private"."is_wallet_member"("id"));



GRANT USAGE ON SCHEMA "private" TO "authenticated";



GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "private"."due_on_or_after"("p_start" "date", "p_freq" "text", "p_from" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."handle_new_user"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."is_wallet_member"("target" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."is_wallet_member"("target" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "private"."issue_invitation"("target" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."my_active_wallet"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."my_pending_wallet"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."notify_partner"("p_wallet" "uuid", "p_type" "text", "p_title" "text", "p_body" "text") FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."set_split"("p_tx" "uuid", "p_percent" numeric) FROM PUBLIC;



REVOKE ALL ON FUNCTION "private"."shares_wallet"("other" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "private"."shares_wallet"("other" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."add_comment"("p_transaction_id" "uuid", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."add_comment"("p_transaction_id" "uuid", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."add_transaction"("p_request_id" "uuid", "p_type" "text", "p_amount" numeric, "p_description" "text", "p_occurred_at" timestamp with time zone, "p_paid_by" "uuid", "p_split_percent" numeric, "p_is_emergency" boolean, "p_emergency_reason" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."add_transaction"("p_request_id" "uuid", "p_type" "text", "p_amount" numeric, "p_description" "text", "p_occurred_at" timestamp with time zone, "p_paid_by" "uuid", "p_split_percent" numeric, "p_is_emergency" boolean, "p_emergency_reason" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."calendar_days"("p_month" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."calendar_days"("p_month" "date") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."cancel_pending_wallet"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_pending_wallet"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_recurring"("p_type" "text", "p_amount" numeric, "p_description" "text", "p_frequency" "text", "p_start_date" "date", "p_paid_by" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_recurring"("p_type" "text", "p_amount" numeric, "p_description" "text", "p_frequency" "text", "p_start_date" "date", "p_paid_by" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_wallet"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_wallet"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."decide_approval"("p_approval_id" "uuid", "p_approve" boolean, "p_split_percent" numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."decide_approval"("p_approval_id" "uuid", "p_approve" boolean, "p_split_percent" numeric) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."decide_deletion"("p_deletion_id" "uuid", "p_approve" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."decide_deletion"("p_deletion_id" "uuid", "p_approve" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."decide_occurrence"("p_occurrence_id" "uuid", "p_confirm" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."decide_occurrence"("p_occurrence_id" "uuid", "p_confirm" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."decide_threshold"("p_change_id" "uuid", "p_approve" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."decide_threshold"("p_change_id" "uuid", "p_approve" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_comment"("p_comment_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_comment"("p_comment_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_comment"("p_comment_id" "uuid", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_comment"("p_comment_id" "uuid", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."edit_transaction"("p_transaction_id" "uuid", "p_request_id" "uuid", "p_amount" numeric, "p_description" "text", "p_split_percent" numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."edit_transaction"("p_transaction_id" "uuid", "p_request_id" "uuid", "p_amount" numeric, "p_description" "text", "p_split_percent" numeric) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."generate_due_occurrences"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."generate_due_occurrences"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."join_wallet"("invite_code" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."join_wallet"("invite_code" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."monthly_report"("p_month" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."monthly_report"("p_month" "date") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."new_invitation_code"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."new_invitation_code"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."propose_threshold"("p_new" numeric) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."propose_threshold"("p_new" numeric) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."request_deletion"("p_transaction_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."request_deletion"("p_transaction_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_recurring_active"("p_id" "uuid", "p_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_recurring_active"("p_id" "uuid", "p_active" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."unpair_wallet"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."unpair_wallet"() TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."approval_requests" TO "service_role";
GRANT SELECT ON TABLE "public"."approval_requests" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."couple_wallets" TO "service_role";
GRANT SELECT ON TABLE "public"."couple_wallets" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."deletion_requests" TO "service_role";
GRANT SELECT ON TABLE "public"."deletion_requests" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."device_tokens" TO "service_role";
GRANT SELECT,DELETE ON TABLE "public"."device_tokens" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."invitations" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."notification_outbox" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."notifications" TO "service_role";
GRANT SELECT ON TABLE "public"."notifications" TO "authenticated";



GRANT UPDATE("read_at") ON TABLE "public"."notifications" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."recurring_occurrences" TO "service_role";
GRANT SELECT ON TABLE "public"."recurring_occurrences" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."recurring_transactions" TO "service_role";
GRANT SELECT ON TABLE "public"."recurring_transactions" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."setting_change_requests" TO "service_role";
GRANT SELECT ON TABLE "public"."setting_change_requests" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."transaction_audit_logs" TO "service_role";
GRANT SELECT ON TABLE "public"."transaction_audit_logs" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."transaction_comments" TO "service_role";
GRANT SELECT ON TABLE "public"."transaction_comments" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."transaction_splits" TO "service_role";
GRANT SELECT ON TABLE "public"."transaction_splits" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."transactions" TO "service_role";
GRANT SELECT ON TABLE "public"."transactions" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."users" TO "service_role";
GRANT SELECT ON TABLE "public"."users" TO "authenticated";



GRANT UPDATE("display_name") ON TABLE "public"."users" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."wallet_members" TO "service_role";
GRANT SELECT ON TABLE "public"."wallet_members" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."wallet_settings" TO "service_role";
GRANT SELECT ON TABLE "public"."wallet_settings" TO "authenticated";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "service_role";







create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();
