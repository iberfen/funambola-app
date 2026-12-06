-- Administrative records for members who do not yet have an app account.
create table public.manual_members (
 id uuid primary key default gen_random_uuid(),
 full_name text not null check(length(btrim(full_name)) between 2 and 120),
 email text not null default '' check(length(email)<=254),
 phone text not null default '' check(length(phone)<=40),
 membership_type text not null check(membership_type in ('regular','occasional')),
 joined_on date,
 paid_through date,
 notes text not null default '' check(length(notes)<=4000),
 linked_user_id uuid unique references public.profiles(id),
 created_by uuid not null default auth.uid() references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(paid_through is null or joined_on is null or paid_through>=joined_on)
);
alter table public.manual_members enable row level security;
revoke all on public.manual_members from anon,authenticated;
grant select,insert,update on public.manual_members to authenticated;
create policy manual_members_admin_read on public.manual_members for select to authenticated using ((select public.is_admin()));
create policy manual_members_admin_insert on public.manual_members for insert to authenticated with check ((select public.is_admin()) and created_by=(select auth.uid()) and linked_user_id is null);
create policy manual_members_admin_update on public.manual_members for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create unique index manual_members_unlinked_email on public.manual_members(lower(btrim(email))) where email<>'' and linked_user_id is null;
create function public.link_manual_member(p_manual_id uuid,p_user_id uuid) returns void language plpgsql security invoker set search_path='' as $$
declare m public.manual_members%rowtype; p public.profiles%rowtype;
begin
 if auth.uid() is null or not public.is_admin() then raise exception 'Solo administradores' using errcode='42501';end if;
 select * into m from public.manual_members where id=p_manual_id and linked_user_id is null for update;
 if not found then raise exception 'Ficha no disponible o ya vinculada';end if;
 select * into p from public.profiles where id=p_user_id for update;
 if not found or p.access_status='blocked' or p.is_admin then raise exception 'Cuenta no válida para vincular';end if;
 if p.membership_type not in ('unassigned',m.membership_type) then raise exception 'El tipo de socio no coincide. Revisa las fichas antes de vincular.';end if;
 if exists(select 1 from public.membership_dues where user_id=p_user_id and (joined_on is not null or paid_through is not null or coalesce(notes,'')<>'')) then
  raise exception 'La cuenta ya tiene una ficha de cuota configurada. Revisa y unifica sus datos antes de vincular.';
 end if;
 update public.profiles set membership_type=m.membership_type where id=p_user_id;
 insert into public.membership_dues(user_id,joined_on,paid_through,notes,configured_at,updated_at)
 values(p_user_id,m.joined_on,m.paid_through,m.notes,now(),now())
 on conflict(user_id) do update set joined_on=excluded.joined_on,paid_through=excluded.paid_through,notes=excluded.notes,configured_at=now(),updated_at=now();
 update public.manual_members set linked_user_id=p_user_id,updated_at=now() where id=p_manual_id;
end;$$;
revoke all on function public.link_manual_member(uuid,uuid) from public,anon;
grant execute on function public.link_manual_member(uuid,uuid) to authenticated;
