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
  old_guard text := $old$    else
      raise exception 'Choose an existing item type';$old$;
  new_cases text := $new$    when 'world_boss_godly_box' then
      item_name := 'Godly Box';
      item_description := 'Contains 1 Mochi Boss Coin, 1 Common Egg, and 1 SSS Syringe.';
    when 'world_boss_mythical_box' then
      item_name := 'Mythical Box';
      item_description := 'Contains 1 Mochi Boss Coin, 1 Common Egg, and 1 S Syringe.';
    when 'world_boss_epic_box' then
      item_name := 'Epic Box';
      item_description := 'Contains 1 Mochi Boss Coin, 1 Common Egg, and 1 A Syringe.';
    when 'world_boss_ticket' then
      item_name := 'World Boss Ticket';
      item_description := 'Use for a 1% chance to receive a Mochi Boss Coin. The ticket is consumed either way.';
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
