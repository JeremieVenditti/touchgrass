-- join_group_with_code was missing its `return gid;` before `end;`, which
-- would raise "control reached end of function without RETURN" at call time
-- despite CREATE FUNCTION succeeding (plpgsql only checks this at runtime).
create or replace function public.join_group_with_code(code text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  gid uuid;
begin
  if auth.uid() is null then
    raise exception 'authentication_required';
  end if;

  if not exists (
    select 1 from public.users u
    where u.id = auth.uid() and u.onboarding_completed_at is not null
  ) then
    raise exception 'profile_required';
  end if;

  select id into gid
  from public.groups
  where invite_code = lower(trim(code));

  if gid is null then
    raise exception 'invalid_invite_code';
  end if;

  insert into public.memberships (group_id, user_id)
  values (gid, auth.uid())
  on conflict (group_id, user_id) do nothing;   -- re-joining is a no-op

  return gid;
end;
$$;
