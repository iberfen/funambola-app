-- Web Push: subscriptions are private per account; events are visible only to their recipient.
create extension if not exists pg_net with schema extensions;
create schema if not exists funambola_private;
revoke all on schema funambola_private from public, anon, authenticated;
grant usage on schema funambola_private to service_role;
create table funambola_private.push_config (id boolean primary key default true check(id), config jsonb not null);
revoke all on funambola_private.push_config from public, anon, authenticated;
grant select on funambola_private.push_config to service_role;
create function public.push_dispatch_config() returns jsonb language sql security invoker set search_path='' as $$ select config from funambola_private.push_config where id $$;
revoke all on function public.push_dispatch_config() from public,anon,authenticated;
grant execute on function public.push_dispatch_config() to service_role;
create table public.push_subscriptions (
 endpoint text primary key check (length(endpoint)<2048 and endpoint ~ '^https://'),
 user_id uuid not null references auth.users(id) on delete cascade,
 subscription jsonb not null check (subscription->>'endpoint'=endpoint and length(subscription->'keys'->>'p256dh') between 80 and 100 and length(subscription->'keys'->>'auth') between 20 and 30),
 created_at timestamptz not null default now()
);
create index push_subscriptions_user on public.push_subscriptions(user_id);
alter table public.push_subscriptions enable row level security;
grant select,insert,delete on public.push_subscriptions to authenticated;
create policy "Own push subscriptions" on public.push_subscriptions for select to authenticated using (user_id=(select auth.uid()));
create policy "Active members register their device" on public.push_subscriptions for insert to authenticated with check (public.is_active() and user_id=(select auth.uid()));
create policy "Own devices can unsubscribe" on public.push_subscriptions for delete to authenticated using (user_id=(select auth.uid()));
create table public.push_notifications (
 id uuid primary key default gen_random_uuid(),recipient_id uuid not null references auth.users(id) on delete cascade,
 category text not null,title text not null,body text not null,target text not null,
 source_key text not null,created_at timestamptz not null default now(),read_at timestamptz,
 sent_at timestamptz,attempts integer not null default 0,claim_until timestamptz,
 unique(recipient_id,source_key)
);
create index push_notifications_recipient on public.push_notifications(recipient_id,created_at desc);
create index push_notifications_pending on public.push_notifications(created_at) where sent_at is null and attempts<5;
alter table public.push_notifications enable row level security;
grant select on public.push_notifications to authenticated;
grant update(read_at) on public.push_notifications to authenticated;
create policy "Read own push notices" on public.push_notifications for select to authenticated using(recipient_id=(select auth.uid()));
create policy "Mark own push notices read" on public.push_notifications for update to authenticated using(recipient_id=(select auth.uid())) with check(recipient_id=(select auth.uid()));
grant all on public.push_notifications,public.push_subscriptions to service_role;
create function public.claim_push_notifications() returns setof public.push_notifications language sql security invoker set search_path='' as $$
 update public.push_notifications n set claim_until=now()+interval '2 minutes',attempts=n.attempts+1
 where n.id in (select id from public.push_notifications where sent_at is null and attempts<5 and (claim_until is null or claim_until<now()) order by created_at for update skip locked limit 100) returning n.*
$$;
revoke all on function public.claim_push_notifications() from public,anon,authenticated;
grant execute on function public.claim_push_notifications() to service_role;
create function funambola_private.kick_push() returns void language plpgsql security definer set search_path='' as $$
declare cfg jsonb;
begin
 if not exists(select 1 from public.push_notifications where sent_at is null and attempts<5 and (claim_until is null or claim_until<now())) then return;end if;
 select config into cfg from funambola_private.push_config where id;
 if cfg is null then return;end if;
 perform net.http_post(url:='https://gnxnqgxugqendcmghyir.supabase.co/functions/v1/push-dispatch',headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(cfg->>'hookToken')),body:='{}'::jsonb,timeout_milliseconds:=10000);
exception when others then raise warning 'Push dispatch will retry on next scheduled run';
end;$$;
revoke all on function funambola_private.kick_push() from public,anon,authenticated;
CREATE OR REPLACE FUNCTION funambola_private.queue_push()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cat text; heading text; msg text; dest text; author uuid; personal uuid; admins boolean:=false; source text; author_name text;
begin
 source:=tg_table_name||':'||new.id::text||':'||tg_op;
 case tg_table_name
 when 'chat_messages' then cat:='chat';heading:='Nuevo mensaje · Funámbola';msg:='Hay un mensaje nuevo en el chat del grupo.';dest:='chat';author:=new.author_id;
 when 'trainings' then cat:='training';heading:='Nuevo entrenamiento · Funámbola';msg:='Se ha publicado un entrenamiento. Abre la app para verlo.';dest:='entrenos';author:=new.creator_id;
 when 'calendar_events' then cat:='calendar';heading:='Nuevo evento · Funámbola';msg:='Hay una novedad en el calendario.';dest:='calendario';author:=new.created_by;
 when 'suggestions' then cat:='admin';heading:='Nuevo aviso en el buzón';msg:='Presidencia: hay una nueva sugerencia o incidencia.';dest:='buzon';admins:=true;
 when 'occasional_applications' then cat:='admin';heading:='Nueva solicitud de socio';msg:='Presidencia: hay una solicitud para revisar.';dest:='acceso';admins:=true;author:=new.user_id;
 when 'profiles' then
   if tg_op='INSERT' and new.access_status='pending' then cat:='admin';heading:='Nueva solicitud de acceso';msg:='Presidencia: hay una cuenta pendiente de revisión.';dest:='acceso';admins:=true;author:=new.id;
   elsif tg_op='UPDATE' and old.access_status is distinct from new.access_status and new.access_status='active' then cat:='account';heading:='Acceso aprobado · Funámbola';msg:='Ya puedes acceder a la aplicación.';dest:='acceso';personal:=new.id;
   else return new; end if;
 when 'training_notifications' then cat:='personal';heading:='Aviso de entrenamiento';msg:='Hay un cambio en uno de tus entrenamientos. Abre la app para revisarlo.';dest:='notificaciones';personal:=new.recipient_id;
 when 'membership_alerts' then cat:='personal';heading:='Aviso de cuota · Funámbola';msg:='Tienes un aviso sobre tu cuota.';dest:='cuotas';personal:=new.user_id;
 else return new;
 end case;
 if tg_table_name in ('trainings','calendar_events') then
   select nullif(btrim(p.full_name),'') into author_name from public.profiles p where p.id=author;
   author_name:=coalesce(author_name,'Un socio');
   msg:=author_name||case when tg_table_name='trainings' then ' ha creado un entrenamiento.' else ' ha creado un evento.' end||' Abre la app para verlo.';
 end if;
 insert into public.push_notifications(recipient_id,category,title,body,target,source_key)
 select p.id,cat,heading,msg,dest,source from public.profiles p
 where p.access_status='active' and (not admins or p.is_admin) and (personal is null or p.id=personal)
 and (author is null or p.id<>author) and exists(select 1 from public.push_subscriptions s where s.user_id=p.id)
 on conflict(recipient_id,source_key) do nothing;
 perform funambola_private.kick_push();
 return new;
end;$function$;
revoke all on function funambola_private.queue_push() from public,anon,authenticated;
create trigger push_chat after insert on public.chat_messages for each row execute function funambola_private.queue_push();
create trigger push_training after insert on public.trainings for each row execute function funambola_private.queue_push();
create trigger push_calendar after insert on public.calendar_events for each row execute function funambola_private.queue_push();
create trigger push_suggestion after insert on public.suggestions for each row execute function funambola_private.queue_push();
create trigger push_application after insert on public.occasional_applications for each row execute function funambola_private.queue_push();
create trigger push_profile after insert or update of access_status on public.profiles for each row execute function funambola_private.queue_push();
create trigger push_cancellation after insert on public.training_notifications for each row execute function funambola_private.queue_push();
create trigger push_membership after insert on public.membership_alerts for each row execute function funambola_private.queue_push();
select cron.schedule('funambola-push-retry','* * * * *',$$select funambola_private.kick_push();$$);
