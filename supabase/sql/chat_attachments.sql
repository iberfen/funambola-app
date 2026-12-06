alter table public.chat_messages add column attachment_path text, add column attachment_name text, add column attachment_type text, add column attachment_size bigint;
alter table public.chat_messages drop constraint chat_messages_body_check;
alter table public.chat_messages add constraint chat_messages_content_check check (char_length(btrim(body)) <= 2000 and (char_length(btrim(body)) >= 1 or attachment_path is not null));
alter table public.chat_messages add constraint chat_messages_attachment_check check ((attachment_path is null and attachment_name is null and attachment_type is null and attachment_size is null) or (attachment_path is not null and attachment_path like author_id::text || '/%' and attachment_path !~ '\.\.' and length(attachment_name) between 1 and 255 and attachment_type is not null and attachment_size between 0 and 20971520));
insert into storage.buckets(id,name,public,file_size_limit) values('chat-files','chat-files',false,20971520);
create policy chat_files_read on storage.objects for select to authenticated using(bucket_id='chat-files' and public.is_active());
create policy chat_files_upload on storage.objects for insert to authenticated with check(bucket_id='chat-files' and public.is_active() and (storage.foldername(name))[1]=(select auth.uid())::text);
create policy chat_files_delete on storage.objects for delete to authenticated using(bucket_id='chat-files' and public.is_active() and ((storage.foldername(name))[1]=(select auth.uid())::text or public.is_admin()));
