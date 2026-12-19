create table if not exists public.game_integrity_audit_events (
  id bigint generated always as identity primary key,
  occurred_at timestamptz not null default clock_timestamp(),
  table_name text not null,
  operation text not null,
  target_profile_id uuid,
  record_id text,
  actor_id uuid,
  actor_role text,
  old_values jsonb,
  new_values jsonb
);

create index if not exists game_integrity_audit_events_recent_idx
  on public.game_integrity_audit_events (occurred_at desc, id desc);
create index if not exists game_integrity_audit_events_profile_recent_idx
  on public.game_integrity_audit_events (target_profile_id, occurred_at desc)
  where target_profile_id is not null;

alter table public.game_integrity_audit_events enable row level security;
revoke all on public.game_integrity_audit_events from public, anon, authenticated, service_role;

create or replace function public.audit_game_integrity_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  old_row jsonb;
  new_row jsonb;
  old_values jsonb;
  new_values jsonb;
  target_profile_id uuid;
  record_id text;
  actor_id uuid;
  actor_subject text;
  actor_role text;
begin
  if tg_op <> 'INSERT' then
    old_row := to_jsonb(old);
  end if;
  if tg_op <> 'DELETE' then
    new_row := to_jsonb(new);
  end if;

  if tg_table_name = 'world_boss_fighters'
    and tg_op = 'UPDATE'
    and old_row ->> 'current_hp' <> '0'
    and new_row ->> 'current_hp' <> '0'
    and old_row ->> 'is_fighting' = new_row ->> 'is_fighting' then
    return new;
  end if;

  case tg_table_name
    when 'inventory_items' then
      old_values := jsonb_build_object(
        'profile_id', old_row -> 'profile_id',
        'item_type', old_row -> 'item_type',
        'quantity', old_row -> 'quantity'
      );
      new_values := jsonb_build_object(
        'profile_id', new_row -> 'profile_id',
        'item_type', new_row -> 'item_type',
        'quantity', new_row -> 'quantity'
      );
      target_profile_id := coalesce(
        nullif(new_row ->> 'profile_id', '')::uuid,
        nullif(old_row ->> 'profile_id', '')::uuid
      );
      record_id := coalesce(new_row ->> 'id', old_row ->> 'id');
    when 'profiles' then
      old_values := jsonb_build_object(
        'role', old_row -> 'role',
        'status', old_row -> 'status',
        'points_balance', old_row -> 'points_balance',
        'fractional_points_balance', old_row -> 'fractional_points_balance',
        'referral_coins', old_row -> 'referral_coins',
        'approval_bonus_awarded_at', old_row -> 'approval_bonus_awarded_at'
      );
      new_values := jsonb_build_object(
        'role', new_row -> 'role',
        'status', new_row -> 'status',
        'points_balance', new_row -> 'points_balance',
        'fractional_points_balance', new_row -> 'fractional_points_balance',
        'referral_coins', new_row -> 'referral_coins',
        'approval_bonus_awarded_at', new_row -> 'approval_bonus_awarded_at'
      );
      target_profile_id := coalesce(
        nullif(new_row ->> 'id', '')::uuid,
        nullif(old_row ->> 'id', '')::uuid
      );
      record_id := coalesce(new_row ->> 'id', old_row ->> 'id');
    when 'owned_pets' then
      old_values := jsonb_build_object(
        'profile_id', old_row -> 'profile_id',
        'pet_id', old_row -> 'pet_id',
        'rarity', old_row -> 'rarity',
        'is_active', old_row -> 'is_active',
        'level', old_row -> 'level',
        'xp', old_row -> 'xp',
        'attack_stat_points', old_row -> 'attack_stat_points',
        'defense_stat_points', old_row -> 'defense_stat_points',
        'hp_stat_points', old_row -> 'hp_stat_points'
      );
      new_values := jsonb_build_object(
        'profile_id', new_row -> 'profile_id',
        'pet_id', new_row -> 'pet_id',
        'rarity', new_row -> 'rarity',
        'is_active', new_row -> 'is_active',
        'level', new_row -> 'level',
        'xp', new_row -> 'xp',
        'attack_stat_points', new_row -> 'attack_stat_points',
        'defense_stat_points', new_row -> 'defense_stat_points',
        'hp_stat_points', new_row -> 'hp_stat_points'
      );
      target_profile_id := coalesce(
        nullif(new_row ->> 'profile_id', '')::uuid,
        nullif(old_row ->> 'profile_id', '')::uuid
      );
      record_id := coalesce(new_row ->> 'id', old_row ->> 'id');
    when 'world_boss_fighters' then
      old_values := jsonb_build_object(
        'week_start', old_row -> 'week_start',
        'profile_id', old_row -> 'profile_id',
        'owned_pet_id', old_row -> 'owned_pet_id',
        'current_hp', old_row -> 'current_hp',
        'max_hp', old_row -> 'max_hp',
        'is_fighting', old_row -> 'is_fighting',
        'fainted_at', old_row -> 'fainted_at'
      );
      new_values := jsonb_build_object(
        'week_start', new_row -> 'week_start',
        'profile_id', new_row -> 'profile_id',
        'owned_pet_id', new_row -> 'owned_pet_id',
        'current_hp', new_row -> 'current_hp',
        'max_hp', new_row -> 'max_hp',
        'is_fighting', new_row -> 'is_fighting',
        'fainted_at', new_row -> 'fainted_at'
      );
      target_profile_id := coalesce(
        nullif(new_row ->> 'profile_id', '')::uuid,
        nullif(old_row ->> 'profile_id', '')::uuid
      );
      record_id := coalesce(new_row ->> 'id', old_row ->> 'id');
    when 'pet_catalog' then
      old_values := jsonb_build_object(
        'name', old_row -> 'name',
        'rarity', old_row -> 'rarity',
        'stock', old_row -> 'stock',
        'price_points', old_row -> 'price_points',
        'price_referral_coins', old_row -> 'price_referral_coins',
        'price_withdrawal_slips', old_row -> 'price_withdrawal_slips',
        'is_active', old_row -> 'is_active'
      );
      new_values := jsonb_build_object(
        'name', new_row -> 'name',
        'rarity', new_row -> 'rarity',
        'stock', new_row -> 'stock',
        'price_points', new_row -> 'price_points',
        'price_referral_coins', new_row -> 'price_referral_coins',
        'price_withdrawal_slips', new_row -> 'price_withdrawal_slips',
        'is_active', new_row -> 'is_active'
      );
      record_id := coalesce(new_row ->> 'id', old_row ->> 'id');
    when 'shop_items' then
      old_values := jsonb_build_object(
        'item_type', old_row -> 'item_type',
        'name', old_row -> 'name',
        'stock', old_row -> 'stock',
        'price_points', old_row -> 'price_points',
        'price_referral_coins', old_row -> 'price_referral_coins',
        'price_withdrawal_slips', old_row -> 'price_withdrawal_slips',
        'is_active', old_row -> 'is_active'
      );
      new_values := jsonb_build_object(
        'item_type', new_row -> 'item_type',
        'name', new_row -> 'name',
        'stock', new_row -> 'stock',
        'price_points', new_row -> 'price_points',
        'price_referral_coins', new_row -> 'price_referral_coins',
        'price_withdrawal_slips', new_row -> 'price_withdrawal_slips',
        'is_active', new_row -> 'is_active'
      );
      record_id := coalesce(new_row ->> 'id', old_row ->> 'id');
    else
      raise exception 'Unsupported game integrity audit table: %', tg_table_name;
  end case;

  if tg_op = 'UPDATE' and old_values is not distinct from new_values then
    return new;
  end if;

  actor_subject := nullif(current_setting('request.jwt.claim.sub', true), '');
  if actor_subject ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    actor_id := actor_subject::uuid;
  end if;
  actor_role := nullif(current_setting('request.jwt.claim.role', true), '');

  insert into public.game_integrity_audit_events (
    table_name,
    operation,
    target_profile_id,
    record_id,
    actor_id,
    actor_role,
    old_values,
    new_values
  )
  values (
    tg_table_name,
    tg_op,
    target_profile_id,
    record_id,
    actor_id,
    actor_role,
    old_values,
    new_values
  );

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end;
$$;

revoke all on function public.audit_game_integrity_change()
  from public, anon, authenticated, service_role;

drop trigger if exists inventory_items_integrity_audit on public.inventory_items;
create trigger inventory_items_integrity_audit
  after insert or update or delete on public.inventory_items
  for each row execute function public.audit_game_integrity_change();

drop trigger if exists profiles_integrity_audit on public.profiles;
create trigger profiles_integrity_audit
  after insert or update or delete on public.profiles
  for each row execute function public.audit_game_integrity_change();

drop trigger if exists owned_pets_integrity_audit on public.owned_pets;
create trigger owned_pets_integrity_audit
  after insert or update or delete on public.owned_pets
  for each row execute function public.audit_game_integrity_change();

drop trigger if exists world_boss_fighters_integrity_audit on public.world_boss_fighters;
create trigger world_boss_fighters_integrity_audit
  after insert or update or delete on public.world_boss_fighters
  for each row execute function public.audit_game_integrity_change();

drop trigger if exists pet_catalog_integrity_audit on public.pet_catalog;
create trigger pet_catalog_integrity_audit
  after insert or update or delete on public.pet_catalog
  for each row execute function public.audit_game_integrity_change();

drop trigger if exists shop_items_integrity_audit on public.shop_items;
create trigger shop_items_integrity_audit
  after insert or update or delete on public.shop_items
  for each row execute function public.audit_game_integrity_change();

create or replace function public.admin_run_game_integrity_check(p_admin_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_role text;
  profile_status text;
  findings jsonb;
  recent_events jsonb;
begin
  select role, status
  into profile_role, profile_status
  from public.profiles
  where id = p_admin_id;

  if not found or profile_role <> 'admin' or profile_status <> 'approved' then
    raise exception 'Approved administrator required';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'code', check_result.code,
        'severity', check_result.severity,
        'count', check_result.issue_count,
        'description', check_result.description
      )
      order by check_result.severity, check_result.code
    ),
    '[]'::jsonb
  )
  into findings
  from (
    select
      'duplicate_inventory_stacks'::text as code,
      'high'::text as severity,
      count(*)::bigint as issue_count,
      'More than one inventory stack exists for the same member and item type.'::text as description
    from (
      select profile_id, item_type
      from public.inventory_items
      group by profile_id, item_type
      having count(*) > 1
    ) as duplicate_stacks
    having count(*) > 0

    union all

    select
      'invalid_inventory_quantity',
      'high',
      count(*)::bigint,
      'An inventory stack has a negative quantity.'
    from public.inventory_items
    where quantity < 0
    having count(*) > 0

    union all

    select
      'negative_points_balance',
      'high',
      count(*)::bigint,
      'A member has a negative MochiPoints balance.'
    from public.profiles
    where points_balance < 0
    having count(*) > 0

    union all

    select
      'invalid_fractional_points',
      'medium',
      count(*)::bigint,
      'A member fractional balance is outside the expected range [0, 1).'
    from public.profiles
    where fractional_points_balance < 0
      or fractional_points_balance >= 1
    having count(*) > 0

    union all

    select
      'negative_referral_coins',
      'high',
      count(*)::bigint,
      'A member has a negative Referral Coin balance.'
    from public.profiles
    where referral_coins < 0
    having count(*) > 0

    union all

    select
      'too_many_active_pets',
      'medium',
      count(*)::bigint,
      'A member has more than six active pets.'
    from (
      select profile_id
      from public.owned_pets
      where is_active
      group by profile_id
      having count(*) > 6
    ) as over_limit
    having count(*) > 0

    union all

    select
      'invalid_world_boss_fighter_hp',
      'high',
      count(*)::bigint,
      'A World Boss fighter has HP outside its allowed range.'
    from public.world_boss_fighters
    where current_hp < 0 or current_hp > max_hp
    having count(*) > 0

    union all

    select
      'invalid_pet_catalog_stock',
      'medium',
      count(*)::bigint,
      'A pet catalog entry has negative stock.'
    from public.pet_catalog
    where stock < 0
    having count(*) > 0

    union all

    select
      'invalid_shop_stock',
      'medium',
      count(*)::bigint,
      'A shop item has negative stock.'
    from public.shop_items
    where stock < 0
    having count(*) > 0
  ) as check_result;

  insert into public.game_integrity_audit_events (
    table_name,
    operation,
    record_id,
    actor_id,
    actor_role,
    new_values
  )
  values (
    'game_integrity_check',
    'CHECK',
    'global',
    p_admin_id,
    'admin',
    jsonb_build_object(
      'finding_count', jsonb_array_length(findings),
      'findings', findings
    )
  );

  select coalesce(
    jsonb_agg(to_jsonb(event_row) order by event_row.occurred_at desc, event_row.id desc),
    '[]'::jsonb
  )
  into recent_events
  from (
    select
      id,
      occurred_at,
      table_name,
      operation,
      target_profile_id,
      record_id,
      actor_id,
      actor_role,
      old_values,
      new_values
    from public.game_integrity_audit_events
    order by occurred_at desc, id desc
    limit 100
  ) as event_row;

  return jsonb_build_object(
    'checkedAt', clock_timestamp(),
    'findings', findings,
    'recentEvents', recent_events
  );
end;
$$;

revoke all on function public.admin_run_game_integrity_check(uuid)
  from public, anon, authenticated;
grant execute on function public.admin_run_game_integrity_check(uuid)
  to service_role;
