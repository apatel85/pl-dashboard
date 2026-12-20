-- 20261220000001_free_pro_licensing.sql
-- P&L Dashboard 8.15: Free plan for anyone + Pro license keys.
-- ADDITIVE ONLY: no existing function, column or row is changed.
--   * pl_licensed_users gets two nullable columns (tier, redeemed_at).
--     tier NULL means "derive from plan", so every existing user keeps
--     full (Pro) access exactly as before.
--   * New table pl_license_keys (RLS on, no policies, no table grants).
--   * New functions:
--       pl_my_license()             -> the signed-in user's plan (Free if no row)
--       pl_redeem_license_key(key)  -> turns a key into Pro for the signed-in user
--       admin_mint_license_key(...) -> admin makes keys (same admin check as
--                                      the existing admin_* functions)
--   The two user functions read the email from the Supabase Auth JWT, so a
--   caller can only read or upgrade their own account.
-- Safe to re-run.

alter table public.pl_licensed_users
  add column if not exists tier        text,
  add column if not exists redeemed_at timestamptz;

create table if not exists public.pl_license_keys (
  key             text primary key,             -- e.g. PLD-3F9A-11C2-90BD
  tier            text not null default 'pro',
  status          text not null default 'issued', -- issued | revoked
  note            text,
  issued_to_email text,
  redeemed_by     text,
  redeemed_at     timestamptz,
  created_at      timestamptz not null default now()
);
alter table public.pl_license_keys enable row level security;
revoke all on table public.pl_license_keys from anon, authenticated;

create or replace function public.pl_my_license()
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(nullif(btrim(auth.jwt() ->> 'email'), ''));
  u public.pl_licensed_users%rowtype;
begin
  if v_email is null then
    return json_build_object('signed_in', false);
  end if;
  select * into u from public.pl_licensed_users where lower(email) = v_email;
  if not found then
    return json_build_object('signed_in', true, 'email', v_email,
      'tier', 'free', 'plan', 'free', 'status', 'active', 'has_row', false);
  end if;
  return json_build_object('signed_in', true, 'email', v_email, 'has_row', true,
    'name', u.name, 'plan', u.plan, 'status', u.status, 'expires_at', u.expires_at,
    'tier', coalesce(u.tier, case when u.plan = 'free' then 'free' else 'pro' end));
end $$;
revoke all on function public.pl_my_license() from public, anon;
grant execute on function public.pl_my_license() to authenticated;

create or replace function public.pl_redeem_license_key(p_key text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(nullif(btrim(auth.jwt() ->> 'email'), ''));
  k public.pl_license_keys%rowtype;
begin
  if v_email is null then
    return json_build_object('success', false, 'error', 'Sign in first, then enter your key.');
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
           redeemed_at = now(), updated_at = now()
     where lower(email) = v_email;
  else
    insert into public.pl_licensed_users(email, plan, status, tier, license_key, redeemed_at, purchase_ref)
    values (v_email, 'lifetime', 'active', k.tier, k.key, now(), 'license_key');
  end if;
  return json_build_object('success', true, 'tier', k.tier);
end $$;
revoke all on function public.pl_redeem_license_key(text) from public, anon;
grant execute on function public.pl_redeem_license_key(text) to authenticated;

create or replace function public.admin_mint_license_key(
  p_email text, p_pin text, p_tier text default 'pro',
  p_note text default null, p_issued_to text default null)
returns json
language plpgsql
security definer
set search_path = public, extensions
as $$
declare v_key text;
begin
  if not public._verify_admin(p_email, p_pin) then
    return json_build_object('success', false, 'error', 'Unauthorized');
  end if;
  loop
    v_key := 'PLD-' || upper(substr(md5(gen_random_uuid()::text), 1, 4) || '-' ||
                             substr(md5(gen_random_uuid()::text), 1, 4) || '-' ||
                             substr(md5(gen_random_uuid()::text), 1, 4));
    exit when not exists (select 1 from public.pl_license_keys where key = v_key);
  end loop;
  insert into public.pl_license_keys(key, tier, note, issued_to_email)
  values (v_key, coalesce(nullif(btrim(p_tier), ''), 'pro'), p_note, lower(nullif(btrim(p_issued_to), '')));
  return json_build_object('success', true, 'key', v_key);
end $$;
revoke all on function public.admin_mint_license_key(text, text, text, text, text) from public;
grant execute on function public.admin_mint_license_key(text, text, text, text, text) to anon, authenticated;
