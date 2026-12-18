alter table public.shop_items
  drop constraint if exists shop_items_item_type_check;

alter table public.shop_items
  add constraint shop_items_item_type_check check (
    item_type is null or item_type in (
      'referred_common_gift_box',
      'welcome_gift_box',
      'world_boss_godly_box',
      'world_boss_mythical_box',
      'world_boss_epic_box',
      'world_boss_consolation_box',
      'world_boss_ticket',
      'egg_shell',
      'soft_leaf',
      'cotton_boll',
      'sweet_berry',
      'driftwood',
      'moon_crystal',
      'common_egg',
      'basic_incubator',
      'cozy_incubator',
      'advanced_incubator',
      'mochi_treat',
      'grooming_brush',
      'decor_soft_bed',
      'decor_plush_toy',
      'decor_star_lamp',
      'withdrawal_slip',
      'syringe_sss',
      'syringe_s',
      'syringe_a',
      'syringe_b',
      'syringe_c',
      'syringe_d',
      'mochi_bun',
      'revive_pill',
      'mochi_boss_coin',
      'potion',
      'max_potion',
      'mochi_candy',
      'mochi_large_candy',
      'damage_juice',
      'strengthening_juice',
      'hp_juice',
      'forbidden_pill',
      'referral_coin'
    )
  );

do $$
declare
  function_definition text;
  old_reward_block text := $old$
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
        );$old$;
  new_reward_block text := $new$
      else
        perform public.add_game_inventory_item(
          ranked_member.profile_id,
          'world_boss_consolation_box',
          'Consolation Box',
          'Contains 100 MochiPoints, 2 Common Eggs, 1 B Syringe, 1 C Syringe, and 1 World Boss Ticket.',
          1
        );$new$;
begin
  select pg_get_functiondef(
    'public.award_due_world_boss_weekly_rewards()'::regprocedure
  )
  into function_definition;

  if function_definition is null then
    raise exception 'Weekly World Boss reward function could not be loaded';
  end if;
  if position(old_reward_block in function_definition) = 0 then
    raise exception 'Could not locate weekly consolation reward grant block';
  end if;

  function_definition := replace(function_definition, old_reward_block, new_reward_block);
  execute function_definition;
end;
$$;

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
  current_balance integer;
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
    when 'world_boss_consolation_box' then
      box_name := 'Consolation Box';
    else
      raise exception 'Choose a valid World Boss reward box';
  end case;

  perform public.consume_game_inventory_item(p_user_id, p_box_type, 1);

  if p_box_type = 'world_boss_consolation_box' then
    update public.profiles
    set points_balance = points_balance + 100
    where id = p_user_id
      and points_balance <= 2147483547
    returning points_balance into current_balance;

    if not found then
      raise exception 'MochiPoint balance limit reached; Consolation Box could not be opened';
    end if;

    insert into public.point_transactions (profile_id, amount, note)
    values (p_user_id, 100, 'World Boss Consolation Box');

    perform public.add_game_inventory_item(
      p_user_id,
      'common_egg',
      'Common Egg',
      'Use an incubator to hatch a pet over time, or a Syringe to hatch instantly.',
      2
    );
    perform public.add_game_inventory_item(
      p_user_id,
      'syringe_b',
      'Syringe (B)',
      'Instantly hatch a Common Egg into a random Rare pet.',
      1
    );
    perform public.add_game_inventory_item(
      p_user_id,
      'syringe_c',
      'Syringe (C)',
      'Instantly hatch a Common Egg into a random Uncommon pet.',
      1
    );
    perform public.add_game_inventory_item(
      p_user_id,
      'world_boss_ticket',
      'World Boss Ticket',
      'Use for a 1% chance to receive a Mochi Boss Coin. The ticket is consumed either way.',
      1
    );

    return jsonb_build_object('boxName', box_name, 'boxType', p_box_type);
  end if;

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
    'boxType', p_box_type,
    'coin', 1,
    'egg', 1,
    'syringe', syringe_type
  );
end;
$$;

revoke all on function public.open_world_boss_reward_box(uuid, text)
  from public, anon, authenticated;
grant execute on function public.open_world_boss_reward_box(uuid, text)
  to service_role;

do $$
declare
  function_definition text;
  old_guard text := $old$    else
      raise exception 'Choose an existing item type';$old$;
  new_cases text := $new$    when 'world_boss_consolation_box' then
      item_name := 'Consolation Box';
      item_description := 'Contains 100 MochiPoints, 2 Common Eggs, 1 B Syringe, 1 C Syringe, and 1 World Boss Ticket.';
    else
      raise exception 'Choose an existing item type';$new$;
begin
  select pg_get_functiondef(
    'public.admin_grant_member_item(uuid, text, integer, uuid)'::regprocedure
  )
  into function_definition;

  if function_definition is null then
    raise exception 'Admin item grant function could not be loaded';
  end if;
  if position(old_guard in function_definition) = 0 then
    raise exception 'Could not locate the admin item grant type guard';
  end if;

  function_definition := replace(function_definition, old_guard, new_cases);
  execute function_definition;
end;
$$;
