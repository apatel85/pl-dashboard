-- Applied to Master_Apps_DB on 2026-12-25 (close_pin_overwrite_and_add_lockout).
-- set_user_pin sets a first PIN only; five wrong PIN tries lock an account for 15 minutes;
-- internal helpers are not callable with the public key.
create or replace function public.set_user_pin(p_email text, p_pin text)
returns json language plpgsql security definer set search_path to 'public','extensions' as $f$
begin
  p_email := lower(trim(p_email));
  if p_pin is null or p_pin !~ '^\d{4}$' then
    return json_build_object('success', false, 'error', 'PIN must be exactly 4 digits.');
  end if;
  update pl_licensed_users
     set pin_hash = crypt(p_pin, gen_salt('bf')), updated_at = now()
   where email = p_email and pin_hash is null;
  if not found then
    if exists (select 1 from pl_licensed_users where email = p_email) then
      return json_build_object('success', false, 'error',
        'A PIN is already set for this account. Reload the page and use Forgot PIN to change it.');
    end if;
    return json_build_object('success', false, 'error', 'User not found.');
  end if;
  return json_build_object('success', true);
end; $f$;

create or replace function public.verify_user_pin(p_email text, p_pin text)
returns json language plpgsql security definer set search_path to 'public','extensions' as $f$
declare v_hash text;
begin
  p_email := lower(trim(p_email));
  if public.pl_pin_is_locked(p_email) then
    return json_build_object('success', false, 'error', 'Too many attempts. Try again in 15 minutes.');
  end if;
  select pin_hash into v_hash from pl_licensed_users where email = p_email;
  if not found then return json_build_object('success', false, 'error', 'User not found.'); end if;
  if v_hash is null then return json_build_object('success', false, 'error', 'no_pin_set'); end if;
  if v_hash = crypt(p_pin, v_hash) then
    perform public.pl_pin_register_success(p_email);
    return json_build_object('success', true);
  end if;
  perform public.pl_pin_register_fail(p_email);
  return json_build_object('success', false, 'error', 'Incorrect PIN.');
end; $f$;

create or replace function public._verify_admin(p_email text, p_pin text)
returns boolean language plpgsql security definer set search_path to 'public','extensions' as $f$
declare v_user pl_licensed_users%rowtype;
begin
  p_email := lower(trim(p_email));
  if public.pl_pin_is_locked(p_email) then return false; end if;
  select * into v_user from pl_licensed_users where email = p_email;
  if not found or not coalesce(v_user.is_admin, false) or v_user.pin_hash is null then return false; end if;
  if v_user.pin_hash = crypt(p_pin, v_user.pin_hash) then
    perform public.pl_pin_register_success(p_email);
    return true;
  end if;
  perform public.pl_pin_register_fail(p_email);
  return false;
end; $f$;

revoke execute on function
  public.reset_user_pin(text,text), public._verify_admin(text,text),
  public.pl_pin_is_locked(text), public.pl_pin_register_fail(text), public.pl_pin_register_success(text)
from public, anon, authenticated;

revoke insert, update, delete, truncate on public.simba_events_ro from anon, authenticated;
