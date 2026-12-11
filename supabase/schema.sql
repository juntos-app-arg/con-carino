-- Con cariño: esquema para Supabase. Ejecutar una vez en el SQL Editor.
create table if not exists public.cc_spaces(
  code text primary key check (code ~ '^[A-Z0-9]{3}-[A-Z0-9]{3}$'),
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.cc_items(
  space_code text not null references public.cc_spaces(code) on delete cascade,
  kind text not null check (kind in ('moment','like','comment','event','bag','name','vote','list','litem','meal')),
  id text not null check (length(id) <= 64),
  data jsonb not null default '{}'::jsonb,
  deleted boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key(space_code,kind,id)
);
alter table public.cc_spaces enable row level security;
alter table public.cc_items enable row level security;
-- Sin políticas: solo se accede por las funciones de abajo, que exigen conocer el código.

create or replace function public.cc_create_space(p_code text,p_settings jsonb) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  insert into cc_spaces(code,settings) values(p_code,coalesce(p_settings,'{}'::jsonb));
  return true;
exception when unique_violation then return false;
end $$;

create or replace function public.cc_get_space(p_code text) returns jsonb
language sql stable security definer set search_path=public as $$
  select jsonb_build_object('settings',s.settings,'items',coalesce((
    select jsonb_agg(jsonb_build_object('kind',i.kind,'id',i.id,'data',i.data,'deleted',i.deleted,'updated_at',i.updated_at))
    from cc_items i where i.space_code=s.code),'[]'::jsonb))
  from cc_spaces s where s.code=p_code
$$;

create or replace function public.cc_update_settings(p_code text,p_settings jsonb) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  update cc_spaces set settings=p_settings,updated_at=now() where code=p_code;
  return found;
end $$;

create or replace function public.cc_upsert_item(p_code text,p_kind text,p_id text,p_data jsonb,p_deleted boolean) returns boolean
language plpgsql security definer set search_path=public as $$
begin
  if not exists(select 1 from cc_spaces where code=p_code) then return false; end if;
  insert into cc_items(space_code,kind,id,data,deleted,updated_at)
  values(p_code,p_kind,p_id,coalesce(p_data,'{}'::jsonb),coalesce(p_deleted,false),now())
  on conflict(space_code,kind,id) do update set data=excluded.data,deleted=excluded.deleted,updated_at=now();
  return true;
end $$;

revoke all on function public.cc_create_space(text,jsonb),public.cc_get_space(text),public.cc_update_settings(text,jsonb),public.cc_upsert_item(text,text,text,jsonb,boolean) from public;
grant execute on function public.cc_create_space(text,jsonb),public.cc_get_space(text),public.cc_update_settings(text,jsonb),public.cc_upsert_item(text,text,text,jsonb,boolean) to anon,authenticated;

-- Fotos de los momentos
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('momentos','momentos',true,26214400,array['image/jpeg','image/png','image/webp','video/mp4','video/webm'])
on conflict(id) do nothing;
drop policy if exists "cc momentos subir" on storage.objects;
create or replace function public.cc_folder_ok(f text) returns boolean
language sql stable security definer set search_path=public as $$
  select exists(select 1 from cc_spaces where replace(code,'-','')=f)
$$;
grant execute on function public.cc_folder_ok(text) to anon,authenticated;
create policy "cc momentos subir" on storage.objects for insert to anon,authenticated
  with check (bucket_id='momentos' and public.cc_folder_ok((storage.foldername(name))[1]));
