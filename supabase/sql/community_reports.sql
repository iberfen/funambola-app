create table public.community_reports (
id uuid primary key default gen_random_uuid(),
author_id uuid not null default auth.uid() references auth.users(id),
author_name text not null check(length(author_name) between 1 and 200),
kind text not null check(kind in ('lost','found','damage')),
title text not null check(length(trim(title)) between 1 and 120),
body text not null check(length(trim(body)) between 1 and 2000),
photo_path text check(photo_path is null or (photo_path like author_id::text || '/%' and photo_path !~ '\.\.')),
status text not null default 'open',
created_at timestamptz not null default now(),
constraint report_status check((kind in ('lost','found') and status in ('open','recovered')) or (kind='damage' and status in ('open','repairing','repaired','replaced')))
);
alter table public.community_reports enable row level security;
grant select,insert,delete on public.community_reports to authenticated;
grant update(status) on public.community_reports to authenticated;
create policy reports_read on public.community_reports for select to authenticated using (public.is_active());
create policy reports_create on public.community_reports for insert to authenticated with check(public.is_active() and author_id=(select auth.uid()) and status='open' and author_name=(select full_name from public.profiles where id=(select auth.uid())));
create policy reports_update on public.community_reports for update to authenticated using(public.is_active() and (author_id=(select auth.uid()) or public.is_admin())) with check(public.is_active() and (author_id=(select auth.uid()) or public.is_admin()));
create policy reports_delete on public.community_reports for delete to authenticated using(public.is_active() and (author_id=(select auth.uid()) or public.is_admin()));
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('community-photos','community-photos',false,8388608,array['image/jpeg','image/png','image/webp']);
create policy report_photos_read on storage.objects for select to authenticated using(bucket_id='community-photos' and public.is_active());
create policy report_photos_upload on storage.objects for insert to authenticated with check(bucket_id='community-photos' and public.is_active() and (storage.foldername(name))[1]=(select auth.uid())::text);
create policy report_photos_delete on storage.objects for delete to authenticated using(bucket_id='community-photos' and public.is_active() and ((storage.foldername(name))[1]=(select auth.uid())::text or public.is_admin()));
create index community_reports_kind_created on public.community_reports(kind,created_at desc);
revoke update on public.community_reports from authenticated; grant update(status) on public.community_reports to authenticated;
