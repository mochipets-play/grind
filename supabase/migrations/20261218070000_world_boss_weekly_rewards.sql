create table if not exists public.world_boss_weekly_reward_distributions (
  week_start date primary key,
  distributed_at timestamptz not null default clock_timestamp()
);

alter table public.world_boss_weekly_reward_distributions enable row level security;
revoke all on public.world_boss_weekly_reward_distributions
  from public, anon, authenticated;

create or replace function public.track_world_boss_weekly_damage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  damage_delta bigint;
begin
  if tg_op = 'INSERT' then
    damage_delta := new.total_damage;
  else
    damage_delta := new.total_damage - old.total_damage;
  end if;

  if damage_delta > 0 then
    insert into public.world_boss_weekly_scores (
      week_start,
      profile_id,
      total_damage
    )
    values (
      new.week_start,
      new.profile_id,
      damage_delta
    )
    on conflict (week_start, profile_id) do update
    set total_damage =
      public.world_boss_weekly_scores.total_damage + excluded.total_damage;
  elsif tg_op = 'INSERT' then
    insert into public.world_boss_weekly_scores (
      week_start,
      profile_id,
      total_damage
    )
    values (
      new.week_start,
      new.profile_id,
      0
    )
    on conflict (week_start, profile_id) do nothing;
  end if;

  return new;
end;
$$;

revoke all on function public.track_world_boss_weekly_damage()
  from public, anon, authenticated;

create or replace function public.award_due_world_boss_weekly_rewards()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  current_week_start date := public.world_boss_week_start(clock_timestamp());
  target_week record;
  boss_row public.world_boss_events%rowtype;
  ranked_member record;
  settled_week date;
  current_balance integer;
begin
  for target_week in
    select distinct score.week_start
    from public.world_boss_weekly_scores as score
    where score.week_start + 7 <= current_week_start
      and not exists (
        select 1
        from public.world_boss_weekly_reward_distributions as distribution
        where distribution.week_start = score.week_start
      )
    order by score.week_start
  loop
    select *
    into boss_row
    from public.world_boss_events
    where week_start = target_week.week_start
    for update;

    if found and boss_row.defeated_at is null then
      perform public.accrue_world_boss_pet_damage(
        target_week.week_start,
        least(boss_row.ends_at, clock_timestamp())
      );
    end if;

    insert into public.world_boss_weekly_reward_distributions (week_start)
    values (target_week.week_start)
    on conflict (week_start) do nothing
    returning week_start into settled_week;

    if not found then
      continue;
    end if;

    for ranked_member in
      select
        ranked.profile_id,
        ranked.rank
      from (
        select
          score.profile_id,
          row_number() over (
            order by score.total_damage desc, score.profile_id
          )::integer as rank
        from public.world_boss_weekly_scores as score
        where score.week_start = target_week.week_start
      ) as ranked
      where ranked.rank <= 10
      order by ranked.rank
    loop
      if ranked_member.rank = 1 then
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'world_boss_godly_box',
          'Godly Box',
          'Contains 1 Mochi Boss Coin, 1 Common Egg, and 1 SSS Syringe.',
          1
        );
      elsif ranked_member.rank = 2 then
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'world_boss_mythical_box',
          'Mythical Box',
          'Contains 1 Mochi Boss Coin, 1 Common Egg, and 1 S Syringe.',
          1
        );
      elsif ranked_member.rank = 3 then
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'world_boss_epic_box',
          'Epic Box',
          'Contains 1 Mochi Boss Coin, 1 Common Egg, and 1 A Syringe.',
          1
        );
      else
        update public.profiles
        set points_balance = points_balance + 100
        where id = ranked_member.profile_id
          and points_balance <= 2147483547
        returning points_balance into current_balance;

        if not found then
          select points_balance
          into current_balance
          from public.profiles
          where id = ranked_member.profile_id;

          if found then
            raise exception 'MochiPoint balance limit reached; weekly leaderboard rewards could not be distributed';
          end if;
          continue;
        end if;

        insert into public.point_transactions (profile_id, amount, note)
        values (
          ranked_member.profile_id,
          100,
          'World Boss weekly leaderboard rank #' || ranked_member.rank::text ||
            ' reward for week starting ' || target_week.week_start::text
        );

        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'common_egg',
          'Common Egg',
          'Use an incubator to hatch a pet over time, or a Syringe to hatch instantly.',
          2
        );
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'syringe_b',
          'Syringe (B)',
          'Instantly hatch a Common Egg into a random Rare pet.',
          1
        );
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'syringe_c',
          'Syringe (C)',
          'Instantly hatch a Common Egg into a random Uncommon pet.',
          1
        );
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'world_boss_ticket',
          'World Boss Ticket',
          'Use for a 1% chance to receive a Mochi Boss Coin. The ticket is consumed either way.',
          1
        );
      end if;
    end loop;
  end loop;
end;
$$;

revoke all on function public.award_due_world_boss_weekly_rewards()
  from public, anon, authenticated;
grant execute on function public.award_due_world_boss_weekly_rewards()
  to service_role;

create or replace function public.open_world_boss_reward_box(
  p_user_id uuid,
  p_box_type text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_status text;
  box_name text;
  syringe_type text;
  syringe_name text;
  syringe_description text;
begin
  select status
  into profile_status
  from public.profiles
  where id = p_user_id
  for update;

  if not found or profile_status <> 'approved' then
    raise exception 'Approved account required';
  end if;

  case p_box_type
    when 'world_boss_godly_box' then
      box_name := 'Godly Box';
      syringe_type := 'syringe_sss';
      syringe_name := 'Syringe (SSS)';
      syringe_description := 'Instantly hatch a Common Egg into a random Godly pet.';
    when 'world_boss_mythical_box' then
      box_name := 'Mythical Box';
      syringe_type := 'syringe_s';
      syringe_name := 'Syringe (S)';
      syringe_description := 'Instantly hatch a Common Egg into a random Mythical pet.';
    when 'world_boss_epic_box' then
      box_name := 'Epic Box';
      syringe_type := 'syringe_a';
      syringe_name := 'Syringe (A)';
      syringe_description := 'Instantly hatch a Common Egg into a random Epic pet.';
    else
      raise exception 'Choose a valid World Boss reward box';
  end case;

  perform public.consume_game_inventory_item(p_user_id, p_box_type, 1);
  perform public.add_game_inventory_item(
    p_user_id,
    'mochi_boss_coin',
    'Mochi Boss Coin',
    'A collectible reward earned from World Boss rankings.',
    1
  );
  perform public.add_game_inventory_item(
    p_user_id,
    'common_egg',
    'Common Egg',
    'Use an incubator to hatch a pet over time, or a Syringe to hatch instantly.',
    1
  );
  perform public.add_game_inventory_item(
    p_user_id,
    syringe_type,
    syringe_name,
    syringe_description,
    1
  );

  return jsonb_build_object(
    'boxName', box_name,
    'coin', 1,
    'egg', 1,
    'syringe', syringe_type
  );
end;
$$;

create or replace function public.use_world_boss_ticket(p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  profile_status text;
  won_coin boolean;
begin
  select status
  into profile_status
  from public.profiles
  where id = p_user_id
  for update;

  if not found or profile_status <> 'approved' then
    raise exception 'Approved account required';
  end if;

  perform public.consume_game_inventory_item(p_user_id, 'world_boss_ticket', 1);
  won_coin := random() < 0.01;

  if won_coin then
    perform public.add_game_inventory_item(
      p_user_id,
      'mochi_boss_coin',
      'Mochi Boss Coin',
      'A collectible reward earned from World Boss rankings.',
      1
    );
  end if;

  return jsonb_build_object('wonCoin', won_coin);
end;
$$;

revoke all on function public.open_world_boss_reward_box(uuid, text)
  from public, anon, authenticated;
revoke all on function public.use_world_boss_ticket(uuid)
  from public, anon, authenticated;
grant execute on function public.open_world_boss_reward_box(uuid, text)
  to service_role;
grant execute on function public.use_world_boss_ticket(uuid)
  to service_role;

do $$
declare
  existing_job_id bigint;
begin
  if not exists (
    select 1 from pg_extension where extname = 'pg_cron'
  ) then
    execute 'create extension pg_cron with schema pg_catalog';
  end if;

  select jobid
  into existing_job_id
  from cron.job
  where jobname = 'world-boss-weekly-rewards';

  if found then
    perform cron.unschedule(existing_job_id);
  end if;

  perform cron.schedule(
    'world-boss-weekly-rewards',
    '* * * * *',
    'select public.award_due_world_boss_weekly_rewards();'
  );
end;
$$;
