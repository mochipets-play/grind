update public.profiles
set referral_code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))
where referral_code is null or btrim(referral_code) = '';

create unique index if not exists profiles_referral_code_unique_idx
  on public.profiles (referral_code)
  where referral_code is not null;

create or replace function public.create_pending_profile()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  submitted_nickname text;
  submitted_code text;
  found_inviter_id uuid;
begin
  submitted_nickname := left(nullif(btrim(new.raw_user_meta_data ->> 'nickname'), ''), 24);
  if char_length(coalesce(submitted_nickname, '')) < 2 then
    submitted_nickname := 'Member-' || left(replace(new.id::text, '-', ''), 6);
  end if;

  insert into public.profiles as existing_profile (
    id,
    email,
    status,
    role,
    nickname,
    referral_code
  )
  values (
    new.id,
    coalesce(new.email, ''),
    'pending',
    'user',
    submitted_nickname,
    upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))
  )
  on conflict (id) do update
    set email = excluded.email,
        nickname = case
          when char_length(btrim(new.raw_user_meta_data ->> 'nickname')) >= 2
            then left(btrim(new.raw_user_meta_data ->> 'nickname'), 24)
          else existing_profile.nickname
        end;

  submitted_code := upper(btrim(coalesce(new.raw_user_meta_data ->> 'referral_code', '')));
  if submitted_code <> '' then
    select id
    into found_inviter_id
    from public.profiles
    where referral_code = submitted_code
    limit 1;

    if found_inviter_id is not null and found_inviter_id <> new.id then
      insert into public.referrals (inviter_id, referred_id, code)
      values (found_inviter_id, new.id, submitted_code)
      on conflict (referred_id) do nothing;
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.create_pending_profile() from public, anon, authenticated;
