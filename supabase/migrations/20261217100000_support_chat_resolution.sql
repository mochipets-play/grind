alter table public.support_conversations
  drop constraint if exists support_conversations_status_check;

update public.support_conversations
set status = 'resolved'
where status = 'closed';

alter table public.support_conversations
  add constraint support_conversations_status_check
  check (status in ('open', 'resolved'));

alter table public.support_conversations
  drop constraint if exists support_conversations_profile_id_key;

create unique index if not exists support_conversations_one_open_per_profile_idx
  on public.support_conversations (profile_id)
  where status = 'open';

create or replace function public.send_support_message(
  p_profile_id uuid,
  p_message text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_conversation_id uuid;
  v_message_id bigint;
  v_created_at timestamptz;
  v_message text := btrim(p_message);
begin
  if v_message is null or char_length(v_message) not between 1 and 2000 then
    raise exception 'Invalid support message';
  end if;

  insert into public.support_conversations (profile_id, status)
  values (p_profile_id, 'open')
  on conflict (profile_id) where status = 'open'
  do update set updated_at = clock_timestamp()
  returning id into v_conversation_id;

  insert into public.support_messages (
    conversation_id,
    sender_id,
    sender_role,
    message
  )
  values (v_conversation_id, p_profile_id, 'user', v_message)
  returning id, created_at into v_message_id, v_created_at;

  return jsonb_build_object(
    'conversationId', v_conversation_id,
    'message', jsonb_build_object(
      'id', v_message_id,
      'sender_role', 'user',
      'message', v_message,
      'created_at', v_created_at
    )
  );
end;
$$;

revoke all on function public.send_support_message(uuid, text)
  from public, anon, authenticated;
grant execute on function public.send_support_message(uuid, text)
  to service_role;
