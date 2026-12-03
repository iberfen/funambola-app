alter table public.push_subscriptions add constraint push_subscription_required_fields check (subscription ? 'endpoint' and subscription ? 'keys' and (subscription->'keys') ? 'p256dh' and (subscription->'keys') ? 'auth');
create function funambola_private.request_push_test() returns uuid language plpgsql security definer set search_path='' as $$
declare uid uuid:=(select auth.uid()); notice uuid;
begin
 if uid is null or not public.is_active() then raise exception 'Se requiere una cuenta activa';end if;
 if not exists(select 1 from public.push_subscriptions where user_id=uid) then raise exception 'Activa primero los avisos en este móvil';end if;
 if exists(select 1 from public.push_notifications where recipient_id=uid and category='test' and created_at>now()-interval '1 minute') then raise exception 'Espera un minuto antes de repetir la prueba';end if;
 insert into public.push_notifications(recipient_id,category,title,body,target,source_key) values(uid,'test','¡Los avisos de Funámbola funcionan!','Esta es tu notificación de prueba.','notificaciones','test:'||gen_random_uuid()) returning id into notice;
 perform funambola_private.kick_push();return notice;
end;$$;
revoke all on function funambola_private.request_push_test() from public,anon;
grant usage on schema funambola_private to authenticated;
grant execute on function funambola_private.request_push_test() to authenticated;
create function public.request_push_test() returns uuid language sql security invoker set search_path='' as $$select funambola_private.request_push_test()$$;
revoke all on function public.request_push_test() from public,anon;
grant execute on function public.request_push_test() to authenticated;
