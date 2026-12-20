-- 20261220000002_free_trial_account.sql
-- Free plan + 14-day Pro trial for anyone who signs in. ADDITIVE ONLY.
--   * pl_licensed_users.trial_ends_at (nullable).
--   * pl_account(email, create): returns plan/tier/trial for an email; with
--     create = true and no row yet, adds a Free row with a 14-day trial.
--     Existing rows are never changed by it.
--   * pl_redeem_key_for_email(email, key): the key itself is the secret, so
--     this works for Google and license-key sign-ins (no Supabase session).
-- Safe to re-run.

alter table public.pl_licensed_users add column if not exists trial_ends_at timestamptz;

create or replace function public.pl_account(p_email text, p_create boolean default false)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(nullif(btrim(p_email), ''));
  u public.pl_licensed_users%rowtype;
begin
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return json_build_object('ok', false, 'error', 'Enter a valid email address.');
  end if;
  select * into u from public.pl_licensed_users where lower(email) = v_email;
  if not found then
    if not p_create then
      return json_build_object('ok', true, 'exists', false, 'tier', 'free');
    end if;
    insert into public.pl_licensed_users(email, plan, status, purchase_ref, trial_ends_at)
    values (v_email, 'free', 'active', 'free_signup', now() + interval '14 days')
    on conflict (email) do nothing;
    select * into u from public.pl_licensed_users where lower(email) = v_email;
  end if;
  return json_build_object('ok', true, 'exists', true, 'email', u.email, 'name', u.name,
    'plan', u.plan, 'status', u.status, 'expires_at', u.expires_at,
    'trial_ends_at', u.trial_ends_at,
    'tier', coalesce(u.tier, case when u.plan = 'free' then 'free' else 'pro' end));
end $$;
revoke all on function public.pl_account(text, boolean) from public;
grant execute on function public.pl_account(text, boolean) to anon, authenticated;

create or replace function public.pl_redeem_key_for_email(p_email text, p_key text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(nullif(btrim(p_email), ''));
  k public.pl_license_keys%rowtype;
begin
  if v_email is null or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return json_build_object('success', false, 'error', 'Enter a valid email address.');
  end if;
  if p_key is null or btrim(p_key) = '' then
    return json_build_object('success', false, 'error', 'Enter your license key.');
  end if;
  select * into k from public.pl_license_keys where key = upper(btrim(p_key)) for update;
  if not found or k.status <> 'issued' then
    return json_build_object('success', false, 'error', 'This license key was not recognized.');
  end if;
  if k.redeemed_at is not null then
    if k.redeemed_by = v_email then
      return json_build_object('success', true, 'tier', k.tier, 'already', true);
    end if;
    return json_build_object('success', false, 'error', 'This license key has already been used.');
  end if;
  update public.pl_license_keys set redeemed_by = v_email, redeemed_at = now() where key = k.key;
  if exists (select 1 from public.pl_licensed_users where lower(email) = v_email) then
    update public.pl_licensed_users
       set tier = k.tier, status = 'active', license_key = k.key,
           plan = case when plan = 'free' then 'lifetime' else plan end,
           redeemed_at = now(), updated_at = now()
     where lower(email) = v_email;
  else
    insert into public.pl_licensed_users(email, plan, status, tier, license_key, redeemed_at, purchase_ref)
    values (v_email, 'lifetime', 'active', k.tier, k.key, now(), 'license_key');
  end if;
  return json_build_object('success', true, 'tier', k.tier);
end $$;
revoke all on function public.pl_redeem_key_for_email(text, text) from public;
grant execute on function public.pl_redeem_key_for_email(text, text) to anon, authenticated;
