begin;
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('customer-avatars','customer-avatars',true,2097152,array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public=true,file_size_limit=2097152,allowed_mime_types=array['image/jpeg','image/png','image/webp'];

drop policy if exists "Customer avatars are publicly readable" on storage.objects;
create policy "Customer avatars are publicly readable" on storage.objects
for select to public using (bucket_id='customer-avatars');

drop policy if exists "Users upload own avatar" on storage.objects;
create policy "Users upload own avatar" on storage.objects
for insert to authenticated with check (bucket_id='customer-avatars' and (storage.foldername(name))[1]=auth.uid()::text);

drop policy if exists "Users update own avatar" on storage.objects;
create policy "Users update own avatar" on storage.objects
for update to authenticated using (bucket_id='customer-avatars' and (storage.foldername(name))[1]=auth.uid()::text)
with check (bucket_id='customer-avatars' and (storage.foldername(name))[1]=auth.uid()::text);

drop policy if exists "Users delete own avatar" on storage.objects;
create policy "Users delete own avatar" on storage.objects
for delete to authenticated using (bucket_id='customer-avatars' and (storage.foldername(name))[1]=auth.uid()::text);
commit;