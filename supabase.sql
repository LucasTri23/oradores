  -- Execute no SQL Editor do Supabase para criar ou atualizar o banco.
  create extension if not exists pgcrypto;

  create table if not exists public.app_records (
    pk uuid primary key default gen_random_uuid(),
    id text not null default gen_random_uuid()::text,
    owner_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
    collection text not null,
    data jsonb not null default '{}'::jsonb,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    updated_by uuid references auth.users(id) default auth.uid(),
    unique (owner_id, collection, id)
  );

  create index if not exists app_records_owner_collection_idx on public.app_records (owner_id, collection);
  alter table public.app_records enable row level security;
  revoke all on table public.app_records from anon;
  grant select, insert, update, delete on table public.app_records to authenticated;

  drop policy if exists "Usuário lê os próprios dados" on public.app_records;
  drop policy if exists "Usuário insere os próprios dados" on public.app_records;
  drop policy if exists "Usuário atualiza os próprios dados" on public.app_records;
  drop policy if exists "Usuário exclui os próprios dados" on public.app_records;
  create policy "Usuário lê os próprios dados" on public.app_records for select to authenticated using ((select auth.uid()) = owner_id);
  create policy "Usuário insere os próprios dados" on public.app_records for insert to authenticated with check ((select auth.uid()) = owner_id);
  create policy "Usuário atualiza os próprios dados" on public.app_records for update to authenticated using ((select auth.uid()) = owner_id) with check ((select auth.uid()) = owner_id);
  create policy "Usuário exclui os próprios dados" on public.app_records for delete to authenticated using ((select auth.uid()) = owner_id);

  create or replace function public.touch_app_record() returns trigger language plpgsql security invoker as $$
  begin new.updated_at=now();new.updated_by=auth.uid();return new;end $$;
  drop trigger if exists app_records_touch on public.app_records;
  create trigger app_records_touch before update on public.app_records for each row execute function public.touch_app_record();

  create table if not exists public.speaker_shares (
    token uuid primary key default gen_random_uuid(),
    owner_id uuid not null references auth.users(id) on delete cascade default auth.uid(),
    payload jsonb not null,
    created_at timestamptz not null default now(),
    expires_at timestamptz not null default (now() + interval '7 days')
  );
  alter table public.speaker_shares enable row level security;
  revoke all on table public.speaker_shares from anon;
  grant select, insert, delete on table public.speaker_shares to authenticated;
  drop policy if exists "Dono gerencia links" on public.speaker_shares;
  create policy "Dono gerencia links" on public.speaker_shares for all to authenticated using ((select auth.uid()) = owner_id) with check ((select auth.uid()) = owner_id);

  create or replace function public.get_shared_speakers(share_token uuid)
  returns jsonb language sql security definer set search_path = public stable as $$
    select payload from public.speaker_shares
    where token = share_token and expires_at > now() and auth.uid() is not null
  $$;
  revoke all on function public.get_shared_speakers(uuid) from public, anon;
  grant execute on function public.get_shared_speakers(uuid) to authenticated;

  -- EQUIPES: execute também este bloco em projetos que já estavam funcionando.
  create table if not exists public.workspaces (id uuid primary key default gen_random_uuid(),name text not null default 'Minha Congregação',public_code text not null default upper(substr(replace(gen_random_uuid()::text,'-',''),1,8)),created_by uuid not null references auth.users(id) on delete cascade,created_at timestamptz not null default now());
  alter table public.workspaces add column if not exists public_code text;
  alter table public.workspaces alter column public_code set default upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  create table if not exists public.workspace_members (workspace_id uuid not null references public.workspaces(id) on delete cascade,user_id uuid not null references auth.users(id) on delete cascade,role text not null default 'editor' check (role in ('owner','editor')),joined_at timestamptz not null default now(),primary key (workspace_id,user_id));
  -- Não remove vínculos existentes automaticamente.
  do $$ begin
    if exists(select 1 from public.workspace_members group by user_id having count(*)>1) then
      raise exception 'Existem contas vinculadas a mais de um workspace. Revise workspace_members e mantenha somente o vínculo correto de cada conta antes de executar esta atualização.';
    end if;
  end $$;
  create unique index if not exists workspace_members_user_id_uidx on public.workspace_members(user_id);
  create table if not exists public.workspace_invites (token uuid primary key default gen_random_uuid(),workspace_id uuid not null references public.workspaces(id) on delete cascade,created_by uuid not null references auth.users(id) on delete cascade,expires_at timestamptz not null default (now() + interval '24 hours'),accepted_by uuid references auth.users(id),accepted_at timestamptz);
  alter table public.app_records add column if not exists workspace_id uuid references public.workspaces(id) on delete cascade;

  do $$ declare uid uuid; wid uuid; begin
    for uid in select distinct owner_id from public.app_records where workspace_id is null loop
      select workspace_id into wid from public.workspace_members where user_id=uid order by joined_at limit 1;
      if wid is null then
        insert into public.workspaces(name,public_code,created_by) values ('Minha Congregação',upper(substr(replace(gen_random_uuid()::text,'-',''),1,8)),uid) returning id into wid;
        insert into public.workspace_members(workspace_id,user_id,role) values(wid,uid,'owner');
      end if;
      update public.app_records set workspace_id=wid where owner_id=uid and workspace_id is null;
    end loop;
  end $$;
  create unique index if not exists app_records_workspace_collection_id_uidx on public.app_records(workspace_id,collection,id);
  create index if not exists app_records_workspace_collection_idx on public.app_records(workspace_id,collection);
  alter table public.app_records drop constraint if exists app_records_owner_id_collection_id_key;

  create or replace function public.is_workspace_member(target uuid) returns boolean language sql security definer stable set search_path=public as $$ select exists(select 1 from public.workspace_members where workspace_id=target and user_id=auth.uid()) $$;
  create or replace function public.ensure_personal_workspace() returns uuid language plpgsql security definer set search_path=public as $$
  declare wid uuid; begin
    if auth.uid() is null then raise exception 'Login necessário'; end if;
    -- Serializa criação e aceite de convite para a mesma conta.
    perform 1 from auth.users where id=auth.uid() for update;
    select workspace_id into wid from public.workspace_members where user_id=auth.uid() order by joined_at limit 1;
    if wid is null then insert into public.workspaces(public_code,created_by) values(upper(substr(replace(gen_random_uuid()::text,'-',''),1,8)),auth.uid()) returning id into wid; insert into public.workspace_members(workspace_id,user_id,role) values(wid,auth.uid(),'owner'); end if;
    return wid;
  end $$;
  create or replace function public.create_workspace_invite(target_workspace uuid) returns uuid language plpgsql security definer set search_path=public as $$
  declare invite_token uuid; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode convidar pessoas'; end if;
    delete from public.workspace_invites where expires_at<now() or (created_by=auth.uid() and accepted_at is not null);
    insert into public.workspace_invites(workspace_id,created_by) values(target_workspace,auth.uid()) returning token into invite_token; return invite_token;
  end $$;
  create or replace function public.accept_workspace_invite(invite_token uuid) returns uuid language plpgsql security definer set search_path=public as $$
  declare wid uuid; begin
    if auth.uid() is null then raise exception 'Entre com Google para aceitar'; end if;
    perform 1 from auth.users where id=auth.uid() for update;
    select workspace_id into wid from public.workspace_invites where token=invite_token and expires_at>now() and accepted_at is null for update;
    if wid is null then raise exception 'Convite inválido, expirado ou já utilizado'; end if;
    if exists(select 1 from public.workspace_members where user_id=auth.uid() and workspace_id<>wid) then
      raise exception 'Esta conta já está vinculada a outra congregação e não pode entrar em outro workspace.';
    end if;
    insert into public.workspace_members(workspace_id,user_id,role) values(wid,auth.uid(),'editor') on conflict do nothing;
    update public.workspace_invites set accepted_by=auth.uid(),accepted_at=now() where token=invite_token; return wid;
  end $$;
  create or replace function public.list_workspace_members(target_workspace uuid)
  returns table(user_id uuid,email text,role text) language sql security definer stable set search_path=public,auth as $$
    select m.user_id,u.email,m.role from public.workspace_members m join auth.users u on u.id=m.user_id
    where m.workspace_id=target_workspace and public.is_workspace_member(target_workspace) order by m.joined_at
  $$;
  create or replace function public.remove_workspace_member(target_workspace uuid,target_user uuid)
  returns boolean language plpgsql security definer set search_path=public as $$
  begin
    perform 1 from public.workspaces where id=target_workspace for update;
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode remover acessos'; end if;
    if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietário não pode ser removido'; end if;
    delete from public.workspace_members where workspace_id=target_workspace and user_id=target_user; return found;
  end $$;

  alter table public.workspaces enable row level security; alter table public.workspace_members enable row level security; alter table public.workspace_invites enable row level security;
  -- Saída voluntária: mantém dados e transfere a propriedade quando necessário.
  create or replace function public.leave_workspace(target_workspace uuid,successor_user uuid default null)
  returns boolean language plpgsql security definer set search_path=public as $$
  declare member_role text; begin
    if auth.uid() is null then raise exception 'Login necessário'; end if;
    perform 1 from auth.users where id=auth.uid() for update;
    perform 1 from public.workspaces where id=target_workspace for update;
    select role into member_role from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() for update;
    if member_role is null then raise exception 'Você não faz parte desta congregação'; end if;
    if member_role='owner' then
      if successor_user is null or successor_user=auth.uid() then raise exception 'Escolha outro integrante para assumir como proprietário'; end if;
      perform 1 from public.workspace_members where workspace_id=target_workspace and user_id=successor_user for update;
      if not found then raise exception 'O novo proprietário precisa fazer parte da congregação'; end if;
      update public.workspace_members set role='owner' where workspace_id=target_workspace and user_id=successor_user;
      -- A conta criadora pode sair sem deixar a propriedade técnica na conta antiga.
      update public.workspaces set created_by=successor_user where id=target_workspace;
    end if;
    -- Links antigos criados por quem sai deixam de conceder acesso à equipe.
    delete from public.workspace_invites where workspace_id=target_workspace and created_by=auth.uid() and accepted_at is null;
    delete from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid();
    return true;
  end $$;
  revoke all on function public.leave_workspace(uuid,uuid) from public,anon;
  grant execute on function public.leave_workspace(uuid,uuid) to authenticated;
  grant select on public.workspaces,public.workspace_members to authenticated;
  revoke all on function public.ensure_personal_workspace() from public,anon;
  revoke all on function public.create_workspace_invite(uuid) from public,anon;
  revoke all on function public.accept_workspace_invite(uuid) from public,anon;
  revoke all on function public.is_workspace_member(uuid) from public,anon;
  revoke all on function public.list_workspace_members(uuid) from public,anon;
  revoke all on function public.remove_workspace_member(uuid,uuid) from public,anon;
  grant execute on function public.ensure_personal_workspace(),public.create_workspace_invite(uuid),public.accept_workspace_invite(uuid),public.is_workspace_member(uuid),public.list_workspace_members(uuid),public.remove_workspace_member(uuid,uuid) to authenticated;
  drop policy if exists "Membros veem a equipe" on public.workspaces;
  create policy "Membros veem a equipe" on public.workspaces for select to authenticated using(public.is_workspace_member(id));
  drop policy if exists "Membros veem participantes" on public.workspace_members;
  create policy "Membros veem participantes" on public.workspace_members for select to authenticated using(public.is_workspace_member(workspace_id));
  do $$ declare pol record; begin for pol in select policyname from pg_policies where schemaname='public' and tablename='app_records' loop execute format('drop policy if exists %I on public.app_records',pol.policyname); end loop; end $$;
  create policy "Equipe lê os dados" on public.app_records for select to authenticated using(public.is_workspace_member(workspace_id));
  create policy "Equipe insere dados" on public.app_records for insert to authenticated with check(public.is_workspace_member(workspace_id) and owner_id=auth.uid());
  create policy "Equipe atualiza dados" on public.app_records for update to authenticated using(public.is_workspace_member(workspace_id)) with check(public.is_workspace_member(workspace_id));
  create policy "Equipe exclui dados" on public.app_records for delete to authenticated using(public.is_workspace_member(workspace_id));

  -- INTEGRIDADE, AUDITORIA E LIXEIRA (seguro para executar novamente).
  delete from public.app_records a using public.app_records b
  where a.pk<b.pk and a.workspace_id=b.workspace_id and a.collection=b.collection
    and ((a.collection in ('programa','sentinela') and a.data->>'data'=b.data->>'data')
      or (a.collection='oradores' and lower(trim(a.data->>'nome'))=lower(trim(b.data->>'nome')) and lower(trim(a.data->>'cong'))=lower(trim(b.data->>'cong'))));
  create unique index if not exists app_records_programa_data_uidx on public.app_records(workspace_id,(data->>'data')) where collection='programa' and data ? 'data';
  create unique index if not exists app_records_sentinela_data_uidx on public.app_records(workspace_id,(data->>'data')) where collection='sentinela' and data ? 'data';
  create unique index if not exists app_records_orador_identidade_uidx on public.app_records(workspace_id,lower(trim(data->>'nome')),lower(trim(data->>'cong'))) where collection='oradores' and data ? 'nome';
  alter table public.app_records drop constraint if exists app_records_required_data_check;
  alter table public.app_records add constraint app_records_required_data_check check(
    (collection not in ('programa','discursos','sentinela') or (data ? 'data' and (data->>'data') ~ '^\d{4}-\d{2}-\d{2}$')) and
    (collection<>'oradores' or length(trim(data->>'nome'))>0)
  ) not valid;

  create table if not exists public.app_record_audit(id bigint generated always as identity primary key,workspace_id uuid,record_id text,collection text,action text not null,old_data jsonb,new_data jsonb,changed_by uuid,changed_at timestamptz not null default now());
  create table if not exists public.app_record_trash(id bigint generated always as identity primary key,workspace_id uuid not null,record_id text not null,collection text not null,data jsonb not null,deleted_by uuid,deleted_at timestamptz not null default now(),recover_until timestamptz not null default(now()+interval '30 days'));
  alter table public.app_record_audit enable row level security;alter table public.app_record_trash enable row level security;
  grant select on public.app_record_audit,public.app_record_trash to authenticated;
  drop policy if exists "Equipe ve auditoria" on public.app_record_audit;create policy "Equipe ve auditoria" on public.app_record_audit for select to authenticated using(public.is_workspace_member(workspace_id));
  drop policy if exists "Equipe ve lixeira" on public.app_record_trash;create policy "Equipe ve lixeira" on public.app_record_trash for select to authenticated using(public.is_workspace_member(workspace_id));
  create or replace function public.audit_app_record() returns trigger language plpgsql security definer set search_path=public as $$ begin
    insert into public.app_record_audit(workspace_id,record_id,collection,action,old_data,new_data,changed_by) values(coalesce(new.workspace_id,old.workspace_id),coalesce(new.id,old.id),coalesce(new.collection,old.collection),tg_op,case when tg_op<>'INSERT' then old.data end,case when tg_op<>'DELETE' then new.data end,auth.uid());
    if tg_op='DELETE' then delete from public.app_record_trash where recover_until<now();insert into public.app_record_trash(workspace_id,record_id,collection,data,deleted_by) values(old.workspace_id,old.id,old.collection,old.data,auth.uid());return old;end if;return new;
  end $$;
  drop trigger if exists app_records_audit on public.app_records;create trigger app_records_audit after insert or update or delete on public.app_records for each row execute function public.audit_app_record();
  create or replace function public.restore_app_record(trash_id bigint) returns boolean language plpgsql security definer set search_path=public as $$ declare item public.app_record_trash;begin
    select * into item from public.app_record_trash where id=trash_id and recover_until>now() and public.is_workspace_member(workspace_id) for update;if item.id is null then return false;end if;
    insert into public.app_records(id,workspace_id,owner_id,collection,data) values(item.record_id,item.workspace_id,auth.uid(),item.collection,item.data) on conflict(workspace_id,collection,id) do update set data=excluded.data;delete from public.app_record_trash where id=trash_id;return true;
  end $$;
  revoke all on function public.restore_app_record(bigint) from public,anon;grant execute on function public.restore_app_record(bigint) to authenticated;

  -- COMPARTILHAMENTO INTERNO DE ORADORES ENTRE CONGREGAÇÕES.
  -- Cada congregação divulga apenas seu código; sua lista de participantes não fica pública.
  create extension if not exists unaccent;
  alter table public.workspaces add column if not exists public_code text;
  update public.workspaces set public_code=upper(substr(replace(id::text,'-',''),1,8)) where public_code is null;
  alter table public.workspaces alter column public_code set default upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  alter table public.workspaces alter column public_code set not null;
  create unique index if not exists workspaces_public_code_uidx on public.workspaces(upper(public_code));

  create or replace function public.normalize_speaker_identity(value text)
  returns text language sql immutable parallel safe set search_path=public,extensions as $$
    select regexp_replace(lower(unaccent(trim(coalesce(value,'')))),'\s+',' ','g')
  $$;

  -- Substitui o índice antigo para também ignorar acentos e espaços repetidos.
  drop index if exists public.app_records_orador_identidade_uidx;
  delete from public.app_records a using public.app_records b
  where a.pk<b.pk and a.workspace_id=b.workspace_id and a.collection='oradores' and b.collection='oradores'
    and public.normalize_speaker_identity(a.data->>'nome')=public.normalize_speaker_identity(b.data->>'nome')
    and public.normalize_speaker_identity(a.data->>'cong')=public.normalize_speaker_identity(b.data->>'cong');
  create unique index if not exists app_records_orador_identidade_uidx on public.app_records(
    workspace_id,public.normalize_speaker_identity(data->>'nome'),public.normalize_speaker_identity(data->>'cong')
  ) where collection='oradores' and data ? 'nome';

  create table if not exists public.speaker_share_invites(
    id uuid primary key default gen_random_uuid(),
    sender_workspace_id uuid not null references public.workspaces(id) on delete cascade,
    recipient_workspace_id uuid not null references public.workspaces(id) on delete cascade,
    created_by uuid not null references auth.users(id) on delete cascade default auth.uid(),
    payload jsonb not null check(jsonb_typeof(payload)='array' and jsonb_array_length(payload)>0),
    status text not null default 'pending' check(status in ('pending','accepted','declined','cancelled','expired')),
    created_at timestamptz not null default now(),
    expires_at timestamptz not null default(now()+interval '7 days'),
    responded_at timestamptz,
    responded_by uuid references auth.users(id),
    check(sender_workspace_id<>recipient_workspace_id)
  );
  create index if not exists speaker_share_invites_recipient_idx on public.speaker_share_invites(recipient_workspace_id,status,created_at desc);
  create index if not exists speaker_share_invites_sender_idx on public.speaker_share_invites(sender_workspace_id,status,created_at desc);
  alter table public.speaker_share_invites enable row level security;
  revoke all on table public.speaker_share_invites from anon,authenticated;

  create or replace function public.get_workspace_share_identity(target_workspace uuid)
  returns table(public_code text,name text) language sql security definer stable set search_path=public as $$
    select w.public_code,w.name from public.workspaces w
    where w.id=target_workspace and public.is_workspace_member(target_workspace)
  $$;

  create or replace function public.set_workspace_display_name(target_workspace uuid,new_name text)
  returns boolean language plpgsql security definer set search_path=public as $$
  begin
    if not public.is_workspace_member(target_workspace) then raise exception 'Sem acesso a esta congregação'; end if;
    if length(trim(new_name))<2 then raise exception 'Informe o nome da congregação'; end if;
    update public.workspaces set name=trim(new_name) where id=target_workspace;return found;
  end $$;

  drop function if exists public.send_speaker_share_invite(text,jsonb);
  create or replace function public.send_speaker_share_invite(sender_workspace uuid,target_code text,speakers jsonb)
  returns uuid language plpgsql security definer set search_path=public as $$
  declare recipient uuid;invite_id uuid;sender_name text;clean_payload jsonb;
  begin
    if auth.uid() is null then raise exception 'Login necessário'; end if;
    if not public.is_workspace_member(sender_workspace) then raise exception 'Congregação remetente não encontrada'; end if;
    select id into recipient from public.workspaces where upper(public_code)=upper(trim(target_code));
    if recipient is null then raise exception 'Código de congregação não encontrado'; end if;
    if recipient=sender_workspace then raise exception 'Escolha outra congregação'; end if;
    if jsonb_typeof(speakers)<>'array' or jsonb_array_length(speakers)=0 then raise exception 'Selecione ao menos um orador'; end if;
    select name into sender_name from public.workspaces where id=sender_workspace;
    select jsonb_agg(jsonb_build_object(
      'nome',trim(item->>'nome'),'cong',coalesce(nullif(trim(item->>'cong'),''),sender_name),
      'tel',item->>'tel','obs',item->>'obs','nota',item->'nota','ultimoDiscurso',item->>'ultimoDiscurso',
      'minhaCongregacao',false,'compartilhadoPorWorkspace',sender_workspace::text
    )) into clean_payload from jsonb_array_elements(speakers) item where length(trim(item->>'nome'))>0;
    if clean_payload is null then raise exception 'Os oradores selecionados são inválidos'; end if;
    insert into public.speaker_share_invites(sender_workspace_id,recipient_workspace_id,payload)
    values(sender_workspace,recipient,clean_payload) returning id into invite_id;
    return invite_id;
  end $$;

  create or replace function public.list_speaker_share_invites()
  returns table(id uuid,direction text,other_congregation text,payload jsonb,status text,created_at timestamptz,expires_at timestamptz)
  language sql security definer stable set search_path=public as $$
    select i.id,
      case when i.recipient_workspace_id=m.workspace_id then 'received' else 'sent' end,
      case when i.recipient_workspace_id=m.workspace_id then sw.name else rw.name end,
      i.payload,case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,
      i.created_at,i.expires_at
    from public.workspace_members m
    join public.speaker_share_invites i on i.recipient_workspace_id=m.workspace_id or i.sender_workspace_id=m.workspace_id
    join public.workspaces sw on sw.id=i.sender_workspace_id join public.workspaces rw on rw.id=i.recipient_workspace_id
    where m.user_id=auth.uid() order by i.created_at desc limit 50
  $$;

  create or replace function public.respond_speaker_share_invite(share_invite_id uuid,accept_invite boolean)
  returns jsonb language plpgsql security definer set search_path=public as $$
  declare inv public.speaker_share_invites;item jsonb;existing_id text;added int:=0;duplicates int:=0;
  begin
    select * into inv from public.speaker_share_invites where id=share_invite_id for update;
    if inv.id is null or not public.is_workspace_member(inv.recipient_workspace_id) then raise exception 'Convite não encontrado'; end if;
    if inv.status<>'pending' or inv.expires_at<=now() then raise exception 'Convite expirado ou já respondido'; end if;
    if not accept_invite then
      update public.speaker_share_invites set status='declined',responded_at=now(),responded_by=auth.uid() where id=share_invite_id;
      return jsonb_build_object('accepted',false,'added',0,'duplicates',0);
    end if;
    for item in select * from jsonb_array_elements(inv.payload) loop
      select id into existing_id from public.app_records
      where workspace_id=inv.recipient_workspace_id and collection='oradores'
        and public.normalize_speaker_identity(data->>'nome')=public.normalize_speaker_identity(item->>'nome')
        and public.normalize_speaker_identity(data->>'cong')=public.normalize_speaker_identity(item->>'cong') limit 1;
      if existing_id is null then
        begin
          insert into public.app_records(workspace_id,owner_id,collection,data)
          values(inv.recipient_workspace_id,auth.uid(),'oradores',item || jsonb_build_object('minhaCongregacao',false,'importadoEm',now()));
          added:=added+1;
        exception when unique_violation then duplicates:=duplicates+1;end;
      else duplicates:=duplicates+1;end if;
      existing_id:=null;
    end loop;
    update public.speaker_share_invites set status='accepted',responded_at=now(),responded_by=auth.uid() where id=share_invite_id;
    return jsonb_build_object('accepted',true,'added',added,'duplicates',duplicates);
  end $$;

  revoke all on function public.get_workspace_share_identity(uuid),public.set_workspace_display_name(uuid,text),public.send_speaker_share_invite(uuid,text,jsonb),public.list_speaker_share_invites(),public.respond_speaker_share_invite(uuid,boolean) from public,anon;
  grant execute on function public.get_workspace_share_identity(uuid),public.set_workspace_display_name(uuid,text),public.send_speaker_share_invite(uuid,text,jsonb),public.list_speaker_share_invites(),public.respond_speaker_share_invite(uuid,boolean) to authenticated;


  -- MÓDULOS (Oradores e Territórios) — seguro para executar novamente.
  -- Cada integrante tem a lista de módulos que pode acessar. O proprietário sempre acessa todos.
  -- Coleções que começam com "terr_" pertencem a Territórios; as demais, a Oradores.
  alter table public.workspace_members add column if not exists modules text[] not null default array['oradores']::text[];
  alter table public.workspace_invites add column if not exists modules text[] not null default array['oradores']::text[];
  update public.workspace_members set modules=array['oradores','territorios'] where role='owner' and not ('territorios'=any(modules));

  create or replace function public.has_workspace_module(target uuid,module_name text) returns boolean language sql security definer stable set search_path=public as $$
    select exists(select 1 from public.workspace_members where workspace_id=target and user_id=auth.uid() and (role='owner' or module_name=any(modules)))
  $$;
  create or replace function public.can_access_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select public.has_workspace_module(target,case when coll like 'terr\_%' then 'territorios' else 'oradores' end)
  $$;
  revoke all on function public.has_workspace_module(uuid,text),public.can_access_collection(uuid,text) from public,anon;
  grant execute on function public.has_workspace_module(uuid,text),public.can_access_collection(uuid,text) to authenticated;

  do $$ declare pol record; begin for pol in select policyname from pg_policies where schemaname='public' and tablename='app_records' loop execute format('drop policy if exists %I on public.app_records',pol.policyname); end loop; end $$;
  create policy "Equipe lê os dados" on public.app_records for select to authenticated using(public.can_access_collection(workspace_id,collection));
  create policy "Equipe insere dados" on public.app_records for insert to authenticated with check(public.can_access_collection(workspace_id,collection) and owner_id=auth.uid());
  create policy "Equipe atualiza dados" on public.app_records for update to authenticated using(public.can_access_collection(workspace_id,collection)) with check(public.can_access_collection(workspace_id,collection));
  create policy "Equipe exclui dados" on public.app_records for delete to authenticated using(public.can_access_collection(workspace_id,collection));

  -- Imagens dos cartões de território não são copiadas para a auditoria (ocupariam muito espaço).
  create or replace function public.audit_app_record() returns trigger language plpgsql security definer set search_path=public as $$
  declare pesado boolean := coalesce(new.collection,old.collection)='terr_tj_cards'; begin
    insert into public.app_record_audit(workspace_id,record_id,collection,action,old_data,new_data,changed_by) values(coalesce(new.workspace_id,old.workspace_id),coalesce(new.id,old.id),coalesce(new.collection,old.collection),tg_op,case when tg_op<>'INSERT' and not pesado then old.data end,case when tg_op<>'DELETE' and not pesado then new.data end,auth.uid());
    if tg_op='DELETE' then delete from public.app_record_trash where recover_until<now();insert into public.app_record_trash(workspace_id,record_id,collection,data,deleted_by) values(old.workspace_id,old.id,old.collection,old.data,auth.uid());return old;end if;return new;
  end $$;

  create or replace function public.list_workspace_members_modules(target_workspace uuid)
  returns table(user_id uuid,email text,role text,modules text[]) language sql security definer stable set search_path=public,auth as $$
    select m.user_id,u.email::text,m.role,case when m.role='owner' then array['oradores','territorios'] else m.modules end
    from public.workspace_members m join auth.users u on u.id=m.user_id
    where m.workspace_id=target_workspace and public.is_workspace_member(target_workspace) order by m.role desc,u.email
  $$;

  create or replace function public.set_member_modules(target_workspace uuid,target_user uuid,new_modules text[]) returns boolean language plpgsql security definer set search_path=public as $$
  declare limpos text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode alterar acessos'; end if;
    if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietário sempre tem acesso a tudo'; end if;
    select coalesce(array_agg(distinct m),'{}') into limpos from unnest(new_modules) m where m in ('oradores','territorios');
    if cardinality(limpos)=0 then raise exception 'Escolha pelo menos um módulo (ou remova o integrante)'; end if;
    update public.workspace_members set modules=limpos where workspace_id=target_workspace and user_id=target_user;
    return found;
  end $$;

  create or replace function public.create_workspace_invite_modules(target_workspace uuid,invite_modules text[]) returns uuid language plpgsql security definer set search_path=public as $$
  declare invite_token uuid; limpos text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode convidar pessoas'; end if;
    select coalesce(array_agg(distinct m),'{}') into limpos from unnest(invite_modules) m where m in ('oradores','territorios');
    if cardinality(limpos)=0 then raise exception 'Escolha pelo menos um módulo'; end if;
    delete from public.workspace_invites where expires_at<now() or (created_by=auth.uid() and accepted_at is not null);
    insert into public.workspace_invites(workspace_id,created_by,modules) values(target_workspace,auth.uid(),limpos) returning token into invite_token; return invite_token;
  end $$;

  -- Mesmo comportamento de antes; agora o convite também define os módulos liberados.
  create or replace function public.accept_workspace_invite(invite_token uuid) returns uuid language plpgsql security definer set search_path=public as $$
  declare wid uuid; mods text[]; begin
    if auth.uid() is null then raise exception 'Entre com Google para aceitar'; end if;
    perform 1 from auth.users where id=auth.uid() for update;
    select workspace_id,modules into wid,mods from public.workspace_invites where token=invite_token and expires_at>now() and accepted_at is null for update;
    if wid is null then raise exception 'Convite inválido, expirado ou já utilizado'; end if;
    if exists(select 1 from public.workspace_members where user_id=auth.uid() and workspace_id<>wid) then
      raise exception 'Esta conta já está vinculada a outra congregação e não pode entrar em outro workspace.';
    end if;
    insert into public.workspace_members(workspace_id,user_id,role,modules) values(wid,auth.uid(),'editor',coalesce(mods,array['oradores']))
      on conflict(workspace_id,user_id) do update set modules=(select array_agg(distinct m) from unnest(public.workspace_members.modules||excluded.modules) m);
    update public.workspace_invites set accepted_by=auth.uid(),accepted_at=now() where token=invite_token; return wid;
  end $$;

  revoke all on function public.list_workspace_members_modules(uuid),public.set_member_modules(uuid,uuid,text[]),public.create_workspace_invite_modules(uuid,text[]),public.accept_workspace_invite(uuid) from public,anon;
  grant execute on function public.list_workspace_members_modules(uuid),public.set_member_modules(uuid,uuid,text[]),public.create_workspace_invite_modules(uuid,text[]),public.accept_workspace_invite(uuid) to authenticated;


  -- ACESSO "SÓ VER" E ARQUIVOS DE TERRITÓRIOS — seguro para executar novamente.
  -- readonly = módulos que a pessoa pode apenas consultar (precisam estar também em modules).
  alter table public.workspace_members add column if not exists readonly text[] not null default '{}'::text[];
  alter table public.workspace_invites add column if not exists readonly text[] not null default '{}'::text[];

  create or replace function public.can_write_module(target uuid,module_name text) returns boolean language sql security definer stable set search_path=public as $$
    select exists(select 1 from public.workspace_members where workspace_id=target and user_id=auth.uid()
      and (role='owner' or (module_name=any(modules) and not module_name=any(readonly))))
  $$;
  create or replace function public.can_write_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select public.can_write_module(target,case when coll like 'terr\_%' then 'territorios' else 'oradores' end)
  $$;
  revoke all on function public.can_write_module(uuid,text),public.can_write_collection(uuid,text) from public,anon;
  grant execute on function public.can_write_module(uuid,text),public.can_write_collection(uuid,text) to authenticated;

  do $$ declare pol record; begin for pol in select policyname from pg_policies where schemaname='public' and tablename='app_records' loop execute format('drop policy if exists %I on public.app_records',pol.policyname); end loop; end $$;
  create policy "Equipe lê os dados" on public.app_records for select to authenticated using(public.can_access_collection(workspace_id,collection));
  create policy "Equipe insere dados" on public.app_records for insert to authenticated with check(public.can_write_collection(workspace_id,collection) and owner_id=auth.uid());
  create policy "Equipe atualiza dados" on public.app_records for update to authenticated using(public.can_write_collection(workspace_id,collection)) with check(public.can_write_collection(workspace_id,collection));
  create policy "Equipe exclui dados" on public.app_records for delete to authenticated using(public.can_write_collection(workspace_id,collection));

  -- A lixeira também respeita o "só ver".
  create or replace function public.restore_app_record(trash_id bigint) returns boolean language plpgsql security definer set search_path=public as $$ declare item public.app_record_trash;begin
    select * into item from public.app_record_trash where id=trash_id and recover_until>now() and public.can_write_collection(workspace_id,collection) for update;if item.id is null then return false;end if;
    insert into public.app_records(id,workspace_id,owner_id,collection,data) values(item.record_id,item.workspace_id,auth.uid(),item.collection,item.data) on conflict(workspace_id,collection,id) do update set data=excluded.data;delete from public.app_record_trash where id=trash_id;return true;
  end $$;

  -- Quem só pode ver não muda o nome da congregação.
  create or replace function public.set_workspace_display_name(target_workspace uuid,new_name text)
  returns boolean language plpgsql security definer set search_path=public as $$
  begin
    if not (public.can_write_module(target_workspace,'oradores') or public.can_write_module(target_workspace,'territorios')) then raise exception 'Sem permissão para alterar esta congregação'; end if;
    if length(trim(new_name))<2 then raise exception 'Informe o nome da congregação'; end if;
    update public.workspaces set name=trim(new_name) where id=target_workspace;return found;
  end $$;

  create or replace function public.list_workspace_access(target_workspace uuid)
  returns table(user_id uuid,email text,role text,modules text[],readonly text[]) language sql security definer stable set search_path=public,auth as $$
    select m.user_id,u.email::text,m.role,
      case when m.role='owner' then array['oradores','territorios'] else m.modules end,
      case when m.role='owner' then '{}'::text[] else m.readonly end
    from public.workspace_members m join auth.users u on u.id=m.user_id
    where m.workspace_id=target_workspace and public.is_workspace_member(target_workspace) order by m.role desc,u.email
  $$;

  create or replace function public.set_member_access(target_workspace uuid,target_user uuid,new_modules text[],new_readonly text[]) returns boolean language plpgsql security definer set search_path=public as $$
  declare mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode alterar acessos'; end if;
    if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietário sempre tem acesso a tudo'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(new_modules) m where m in ('oradores','territorios');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo (ou remova o integrante)'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(new_readonly,'{}')) r where r=any(mods);
    update public.workspace_members set modules=mods,readonly=ro where workspace_id=target_workspace and user_id=target_user;
    return found;
  end $$;

  create or replace function public.create_workspace_invite_access(target_workspace uuid,invite_modules text[],invite_readonly text[]) returns uuid language plpgsql security definer set search_path=public as $$
  declare invite_token uuid; mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode convidar pessoas'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(invite_modules) m where m in ('oradores','territorios');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(invite_readonly,'{}')) r where r=any(mods);
    delete from public.workspace_invites where expires_at<now() or (created_by=auth.uid() and accepted_at is not null);
    insert into public.workspace_invites(workspace_id,created_by,modules,readonly) values(target_workspace,auth.uid(),mods,ro) returning token into invite_token; return invite_token;
  end $$;

  create or replace function public.accept_workspace_invite(invite_token uuid) returns uuid language plpgsql security definer set search_path=public as $$
  declare wid uuid; mods text[]; ro text[]; begin
    if auth.uid() is null then raise exception 'Entre com Google para aceitar'; end if;
    perform 1 from auth.users where id=auth.uid() for update;
    select workspace_id,modules,readonly into wid,mods,ro from public.workspace_invites where token=invite_token and expires_at>now() and accepted_at is null for update;
    if wid is null then raise exception 'Convite inválido, expirado ou já utilizado'; end if;
    if exists(select 1 from public.workspace_members where user_id=auth.uid() and workspace_id<>wid) then
      raise exception 'Esta conta já está vinculada a outra congregação e não pode entrar em outro workspace.';
    end if;
    insert into public.workspace_members(workspace_id,user_id,role,modules,readonly) values(wid,auth.uid(),'editor',coalesce(mods,array['oradores']),coalesce(ro,'{}'))
      on conflict(workspace_id,user_id) do update set
        modules=(select array_agg(distinct m) from unnest(public.workspace_members.modules||excluded.modules) m),
        -- Continua "só ver" apenas no que nenhum dos dois acessos libera para editar.
        readonly=coalesce((select array_agg(distinct r) from unnest(public.workspace_members.readonly||excluded.readonly) r
          where not (r=any(public.workspace_members.modules) and not r=any(public.workspace_members.readonly))
            and not (r=any(excluded.modules) and not r=any(excluded.readonly))),'{}');
    update public.workspace_invites set accepted_by=auth.uid(),accepted_at=now() where token=invite_token; return wid;
  end $$;

  revoke all on function public.list_workspace_access(uuid),public.set_member_access(uuid,uuid,text[],text[]),public.create_workspace_invite_access(uuid,text[],text[]),public.accept_workspace_invite(uuid),public.restore_app_record(bigint),public.set_workspace_display_name(uuid,text) from public,anon;
  grant execute on function public.list_workspace_access(uuid),public.set_member_access(uuid,uuid,text[],text[]),public.create_workspace_invite_access(uuid,text[],text[]),public.accept_workspace_invite(uuid),public.restore_app_record(bigint),public.set_workspace_display_name(uuid,text) to authenticated;

  -- Cartões de mapa ficam no Storage (pasta = id da congregação), não dentro do banco.
  insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
    values('territorios','territorios',false,5242880,array['image/jpeg','image/png','image/webp'])
    on conflict(id) do nothing;
  create or replace function public.storage_workspace(object_name text) returns uuid language plpgsql immutable as $$
  begin return split_part(object_name,'/',1)::uuid; exception when others then return null; end $$;
  grant execute on function public.storage_workspace(text) to authenticated;
  drop policy if exists "Territórios lê arquivos" on storage.objects;
  drop policy if exists "Territórios envia arquivos" on storage.objects;
  drop policy if exists "Territórios altera arquivos" on storage.objects;
  drop policy if exists "Territórios exclui arquivos" on storage.objects;
  create policy "Territórios lê arquivos" on storage.objects for select to authenticated using(bucket_id='territorios' and public.has_workspace_module(public.storage_workspace(name),'territorios'));
  create policy "Territórios envia arquivos" on storage.objects for insert to authenticated with check(bucket_id='territorios' and public.can_write_module(public.storage_workspace(name),'territorios'));
  create policy "Territórios altera arquivos" on storage.objects for update to authenticated using(bucket_id='territorios' and public.can_write_module(public.storage_workspace(name),'territorios')) with check(bucket_id='territorios' and public.can_write_module(public.storage_workspace(name),'territorios'));
  create policy "Territórios exclui arquivos" on storage.objects for delete to authenticated using(bucket_id='territorios' and public.can_write_module(public.storage_workspace(name),'territorios'));

  -- Arquivos do discurso da semana (.jwpub / .jwlplaylist) no Oradores: ver migrations/20261124-oradores-arquivos.sql.
  insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
    values('oradores','oradores',false,52428800,array['application/octet-stream'])
    on conflict(id) do update set file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

  create or replace function public.oradores_arquivo_data(object_name text) returns date language plpgsql immutable as $$
  begin
    if split_part(object_name,'/',2)<>'discursos' then return null; end if;
    return split_part(object_name,'/',3)::date;
  exception when others then return null; end $$;
  create or replace function public.oradores_hoje() returns date language sql stable as $$
    select (now() at time zone 'America/Sao_Paulo')::date
  $$;
  grant execute on function public.oradores_arquivo_data(text),public.oradores_hoje() to authenticated;

  drop policy if exists "Oradores lê arquivos" on storage.objects;
  drop policy if exists "Oradores envia arquivos" on storage.objects;
  drop policy if exists "Oradores exclui arquivos" on storage.objects;
  create policy "Oradores lê arquivos" on storage.objects for select to authenticated
    using(bucket_id='oradores' and public.has_workspace_module(public.storage_workspace(name),'oradores'));
  create policy "Oradores envia arquivos" on storage.objects for insert to authenticated
    with check(bucket_id='oradores'
      and public.can_write_module(public.storage_workspace(name),'oradores')
      and name ~* '^[0-9a-f-]{36}/discursos/[0-9]{4}-[0-9]{2}-[0-9]{2}/[^/]+\.(jwpub|jwlplaylist)$'
      and public.oradores_hoje() between date_trunc('week',public.oradores_arquivo_data(name))::date and public.oradores_arquivo_data(name));
  create policy "Oradores exclui arquivos" on storage.objects for delete to authenticated
    using(bucket_id='oradores' and (
      public.can_write_module(public.storage_workspace(name),'oradores')
      or (public.has_workspace_module(public.storage_workspace(name),'oradores')
          and public.oradores_arquivo_data(name) < date_trunc('week',public.oradores_hoje())::date)));


  -- MÓDULO DESIGNAÇÕES (indicadores, microfones, áudio e vídeo, presidente e leitor) — seguro para executar novamente.
  -- Coleções que começam com "desig_" pertencem a Designações.
  create or replace function public.module_of_collection(coll text) returns text language sql immutable as $$
    select case when left(coll,4)='pub_' then 'publicacoes' when coll like 'terr\_%' then 'territorios' when coll like 'desig\_%' then 'designacoes' else 'oradores' end
  $$;
  create or replace function public.can_access_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select public.has_workspace_module(target,public.module_of_collection(coll))
  $$;
  create or replace function public.can_write_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select public.can_write_module(target,public.module_of_collection(coll))
  $$;
  grant execute on function public.module_of_collection(text) to authenticated;

  create or replace function public.list_workspace_access(target_workspace uuid)
  returns table(user_id uuid,email text,role text,modules text[],readonly text[]) language sql security definer stable set search_path=public,auth as $$
    select m.user_id,u.email::text,m.role,
      case when m.role='owner' then array['oradores','territorios','designacoes','publicacoes'] else m.modules end,
      case when m.role='owner' then '{}'::text[] else m.readonly end
    from public.workspace_members m join auth.users u on u.id=m.user_id
    where m.workspace_id=target_workspace and public.is_workspace_member(target_workspace) order by m.role desc,u.email
  $$;

  create or replace function public.set_member_access(target_workspace uuid,target_user uuid,new_modules text[],new_readonly text[]) returns boolean language plpgsql security definer set search_path=public as $$
  declare mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode alterar acessos'; end if;
    if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietário sempre tem acesso a tudo'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(new_modules) m where m in ('oradores','territorios','designacoes','publicacoes');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo (ou remova o integrante)'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(new_readonly,'{}')) r where r=any(mods);
    update public.workspace_members set modules=mods,readonly=ro where workspace_id=target_workspace and user_id=target_user;
    return found;
  end $$;

  create or replace function public.create_workspace_invite_access(target_workspace uuid,invite_modules text[],invite_readonly text[]) returns uuid language plpgsql security definer set search_path=public as $$
  declare invite_token uuid; mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode convidar pessoas'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(invite_modules) m where m in ('oradores','territorios','designacoes','publicacoes');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(invite_readonly,'{}')) r where r=any(mods);
    delete from public.workspace_invites where expires_at<now() or (created_by=auth.uid() and accepted_at is not null);
    insert into public.workspace_invites(workspace_id,created_by,modules,readonly) values(target_workspace,auth.uid(),mods,ro) returning token into invite_token; return invite_token;
  end $$;

  revoke all on function public.list_workspace_access(uuid),public.set_member_access(uuid,uuid,text[],text[]),public.create_workspace_invite_access(uuid,text[],text[]) from public,anon;
  grant execute on function public.list_workspace_access(uuid),public.set_member_access(uuid,uuid,text[],text[]),public.create_workspace_invite_access(uuid,text[],text[]) to authenticated;


  -- DADOS DA CONGREGAÇÃO (pessoas e eventos) — seguro para executar novamente.
  -- Coleções que começam com "cong_" são de todos: qualquer integrante vê; quem edita algum módulo pode alterar.
  create or replace function public.can_access_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select case when coll like 'cong\_%' then public.is_workspace_member(target)
      else public.has_workspace_module(target,public.module_of_collection(coll)) end
  $$;
  create or replace function public.can_write_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select case when coll like 'cong\_%' then (public.can_write_module(target,'oradores') or public.can_write_module(target,'territorios') or public.can_write_module(target,'designacoes') or public.can_write_module(target,'publicacoes'))
      else public.can_write_module(target,public.module_of_collection(coll)) end
  $$;


-- Escolha única por congregação; NULL em modules_configured_at solicita a escolha ao proprietário.
begin;
alter table public.workspaces add column if not exists enabled_modules text[] not null default array['oradores','territorios','designacoes','publicacoes']::text[];
alter table public.workspaces add column if not exists modules_configured_at timestamptz;

create or replace function public.set_workspace_modules(target_workspace uuid,new_modules text[])
returns boolean language plpgsql security definer set search_path=public as $$
begin
  perform 1 from public.workspaces where id=target_workspace for update;
  if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then
    raise exception 'Somente o proprietário pode escolher os módulos da congregação';
  end if;
  if new_modules is null or cardinality(new_modules)=0 or array_position(new_modules,null) is not null
    or not new_modules <@ array['oradores','territorios','designacoes','publicacoes']::text[] then
    raise exception 'Escolha pelo menos um módulo válido';
  end if;
  update public.workspaces set enabled_modules=array(select distinct unnest(new_modules)),modules_configured_at=now() where id=target_workspace;
  return found;
end $$;
revoke all on function public.set_workspace_modules(uuid,text[]) from public,anon;
grant execute on function public.set_workspace_modules(uuid,text[]) to authenticated;
-- Alterações de módulos passam exclusivamente pela função acima.
revoke update on public.workspaces from authenticated;

create or replace function public.has_workspace_module(target uuid,module_name text)
returns boolean language sql security definer stable set search_path=public as $$
  select exists(select 1 from public.workspace_members m join public.workspaces w on w.id=m.workspace_id
    where m.workspace_id=target and m.user_id=auth.uid() and module_name=any(w.enabled_modules)
    and (m.role='owner' or module_name=any(m.modules)))
$$;
create or replace function public.can_write_module(target uuid,module_name text)
returns boolean language sql security definer stable set search_path=public as $$
  select exists(select 1 from public.workspace_members m join public.workspaces w on w.id=m.workspace_id
    where m.workspace_id=target and m.user_id=auth.uid() and module_name=any(w.enabled_modules)
    and (m.role='owner' or (module_name=any(m.modules) and not module_name=any(m.readonly))))
$$;
revoke all on function public.has_workspace_module(uuid,text),public.can_write_module(uuid,text) from public,anon;
grant execute on function public.has_workspace_module(uuid,text),public.can_write_module(uuid,text) to authenticated;

create or replace function public.set_workspace_display_name(target_workspace uuid,new_name text)
returns boolean language plpgsql security definer set search_path=public as $$
begin
  if not (public.can_write_module(target_workspace,'oradores') or public.can_write_module(target_workspace,'territorios') or public.can_write_module(target_workspace,'designacoes') or public.can_write_module(target_workspace,'publicacoes')) then
    raise exception 'Sem permissão para alterar esta congregação';
  end if;
  if length(trim(new_name))<2 then raise exception 'Informe o nome da congregação'; end if;
  update public.workspaces set name=trim(new_name) where id=target_workspace;return found;
end $$;
commit;


-- Publicações: execute este arquivo no SQL Editor do Supabase uma vez.
-- Não altera o estoque nem habilita o módulo em congregações existentes.
begin;
create or replace function public.module_of_collection(coll text) returns text language sql immutable as $$
    select case when left(coll,4)='pub_' then 'publicacoes' when coll like 'terr\_%' then 'territorios' when coll like 'desig\_%' then 'designacoes' else 'oradores' end
  $$;

create or replace function public.set_member_access(target_workspace uuid,target_user uuid,new_modules text[],new_readonly text[]) returns boolean language plpgsql security definer set search_path=public as $$
  declare mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode alterar acessos'; end if;
    if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietário sempre tem acesso a tudo'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(new_modules) m where m in ('oradores','territorios','designacoes','publicacoes');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo (ou remova o integrante)'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(new_readonly,'{}')) r where r=any(mods);
    update public.workspace_members set modules=mods,readonly=ro where workspace_id=target_workspace and user_id=target_user;
    return found;
  end $$;

create or replace function public.create_workspace_invite_access(target_workspace uuid,invite_modules text[],invite_readonly text[]) returns uuid language plpgsql security definer set search_path=public as $$
  declare invite_token uuid; mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode convidar pessoas'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(invite_modules) m where m in ('oradores','territorios','designacoes','publicacoes');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(invite_readonly,'{}')) r where r=any(mods);
    delete from public.workspace_invites where expires_at<now() or (created_by=auth.uid() and accepted_at is not null);
    insert into public.workspace_invites(workspace_id,created_by,modules,readonly) values(target_workspace,auth.uid(),mods,ro) returning token into invite_token; return invite_token;
  end $$;

create or replace function public.list_workspace_access(target_workspace uuid)
  returns table(user_id uuid,email text,role text,modules text[],readonly text[]) language sql security definer stable set search_path=public,auth as $$
    select m.user_id,u.email::text,m.role,
      case when m.role='owner' then array['oradores','territorios','designacoes','publicacoes'] else m.modules end,
      case when m.role='owner' then '{}'::text[] else m.readonly end
    from public.workspace_members m join auth.users u on u.id=m.user_id
    where m.workspace_id=target_workspace and public.is_workspace_member(target_workspace) order by m.role desc,u.email
  $$;

create or replace function public.set_workspace_modules(target_workspace uuid,new_modules text[])
returns boolean language plpgsql security definer set search_path=public as $$
begin
  perform 1 from public.workspaces where id=target_workspace for update;
  if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then
    raise exception 'Somente o proprietário pode escolher os módulos da congregação';
  end if;
  if new_modules is null or cardinality(new_modules)=0 or array_position(new_modules,null) is not null
    or not new_modules <@ array['oradores','territorios','designacoes','publicacoes']::text[] then
    raise exception 'Escolha pelo menos um módulo válido';
  end if;
  update public.workspaces set enabled_modules=array(select distinct unnest(new_modules)),modules_configured_at=now() where id=target_workspace;
  return found;
end $$;

create or replace function public.can_write_collection(target uuid,coll text) returns boolean language sql security definer stable set search_path=public as $$
    select case when left(coll,4)='pub_' then false when coll like 'cong\_%' then (public.can_write_module(target,'oradores') or public.can_write_module(target,'territorios') or public.can_write_module(target,'designacoes') or public.can_write_module(target,'publicacoes'))
      else public.can_write_module(target,public.module_of_collection(coll)) end
  $$;

create or replace function public.set_workspace_display_name(target_workspace uuid,new_name text)
returns boolean language plpgsql security definer set search_path=public as $$
begin
  if not (public.can_write_module(target_workspace,'oradores') or public.can_write_module(target_workspace,'territorios') or public.can_write_module(target_workspace,'designacoes') or public.can_write_module(target_workspace,'publicacoes')) then
    raise exception 'Sem permissão para alterar esta congregação';
  end if;
  if length(trim(new_name))<2 then raise exception 'Informe o nome da congregação'; end if;
  update public.workspaces set name=trim(new_name) where id=target_workspace;return found;
end $$;

alter table public.workspaces alter column enabled_modules set default array['oradores','territorios','designacoes','publicacoes']::text[];
create or replace function public.save_publication_order(target_workspace uuid,order_id text,expected_revision integer,payload jsonb)
returns integer language plpgsql security definer set search_path=public as $$
declare current_data jsonb; next_revision integer; item jsonb; qty integer; sent integer; received integer; delivered integer;
begin
  perform 1 from public.workspaces where id=target_workspace for update;
  if not public.can_write_module(target_workspace,'publicacoes') then raise exception 'Sem permissão para editar Publicações'; end if;
  if order_id is null or length(order_id)>100 or length(order_id)=0 or expected_revision is null or expected_revision<0 then raise exception 'Pedido inválido'; end if;
  select data into current_data from public.app_records where workspace_id=target_workspace and collection='pub_pedidos' and id=order_id for update;
  if (current_data is null and expected_revision<>0) or (current_data is not null and coalesce((current_data->>'revision')::integer,0)<>expected_revision) then raise exception 'Pedido alterado por outra pessoa'; end if;
  if payload->>'solicitanteTipo' is null or payload->>'solicitanteTipo' not in ('pessoa','congregacao') or coalesce(length(trim(payload->>'nome')),0)=0 or coalesce(payload->>'data','') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Informe solicitante e data'; end if;
  if jsonb_typeof(payload->'itens') is distinct from 'array' then raise exception 'Informe as publicações'; end if;
  if jsonb_array_length(payload->'itens') not between 1 and 200 then raise exception 'Informe entre 1 e 200 publicações'; end if;
  for item in select * from jsonb_array_elements(payload->'itens') loop
    if coalesce(length(trim(item->>'codigo')),0)=0 or coalesce(length(trim(item->>'titulo')),0)=0 or coalesce(length(trim(item->>'idioma')),0)=0 then raise exception 'Publicação incompleta'; end if;
    if jsonb_typeof(item->'quantidade') is distinct from 'number' or jsonb_typeof(item->'enviado') is distinct from 'number' or jsonb_typeof(item->'recebido') is distinct from 'number' or jsonb_typeof(item->'entregue') is distinct from 'number' or coalesce(item->>'quantidade','') !~ '^\d{1,7}$' or coalesce(item->>'enviado','') !~ '^\d{1,7}$' or coalesce(item->>'recebido','') !~ '^\d{1,7}$' or coalesce(item->>'entregue','') !~ '^\d{1,7}$' then raise exception 'Quantidades inválidas'; end if;
    qty:=(item->>'quantidade')::integer; sent:=(item->>'enviado')::integer; received:=(item->>'recebido')::integer; delivered:=(item->>'entregue')::integer;
    if qty not between 1 and 1000000 or sent>qty or received>sent or delivered>received or (payload->>'solicitanteTipo'='congregacao' and delivered<>0) then raise exception 'Confira as quantidades do pedido'; end if;
  end loop;
  next_revision:=expected_revision+1;
  insert into public.app_records(id,workspace_id,owner_id,collection,data)
  values(order_id,target_workspace,auth.uid(),'pub_pedidos',payload||jsonb_build_object('revision',next_revision,'atualizadoEm',now(),'atualizadoPor',auth.uid()))
  on conflict(workspace_id,collection,id) do update set data=excluded.data;
  return next_revision;
end $$;

create or replace function public.save_publication_inventory(target_workspace uuid,reference_month text,expected_revision integer,payload jsonb)
returns integer language plpgsql security definer set search_path=public as $$
declare current_data jsonb; next_revision integer; item jsonb;
begin
  perform 1 from public.workspaces where id=target_workspace for update;
  if not public.can_write_module(target_workspace,'publicacoes') then raise exception 'Sem permissão para editar Publicações'; end if;
  if reference_month is null or reference_month !~ '^20\d{2}-(0[1-9]|1[0-2])$' or expected_revision is null or expected_revision<0 then raise exception 'Mês inválido'; end if;
  select data into current_data from public.app_records where workspace_id=target_workspace and collection='pub_estoque' and id=reference_month for update;
  if (current_data is null and expected_revision<>0) or (current_data is not null and coalesce((current_data->>'revision')::integer,0)<>expected_revision) then raise exception 'Relatório alterado por outra pessoa'; end if;
  if jsonb_typeof(payload->'itens') is distinct from 'array' then raise exception 'Relatório inválido'; end if;
  if jsonb_array_length(payload->'itens') not between 1 and 2000 then raise exception 'Relatório inválido'; end if;
  for item in select * from jsonb_array_elements(payload->'itens') loop
    if coalesce(length(trim(item->>'codigo')),0)=0 or coalesce(length(trim(item->>'titulo')),0)=0 or coalesce(length(trim(item->>'idioma')),0)=0 or coalesce(item->>'quantidade','') !~ '^\d{1,7}$' then raise exception 'Item do relatório inválido'; end if;
    if (item->>'quantidade')::integer>1000000 then raise exception 'Quantidade inválida'; end if;
  end loop;
  if not starts_with(coalesce(payload->>'arquivo',''),target_workspace::text||'/'||reference_month||'/') then raise exception 'Arquivo inválido'; end if;
  next_revision:=expected_revision+1;
  insert into public.app_records(id,workspace_id,owner_id,collection,data)
  values(reference_month,target_workspace,auth.uid(),'pub_estoque',payload||jsonb_build_object('mes',reference_month,'revision',next_revision,'importadoEm',now()))
  on conflict(workspace_id,collection,id) do update set data=excluded.data;
  return next_revision;
end $$;
revoke all on function public.save_publication_order(uuid,text,integer,jsonb),public.save_publication_inventory(uuid,text,integer,jsonb) from public,anon;
grant execute on function public.save_publication_order(uuid,text,integer,jsonb),public.save_publication_inventory(uuid,text,integer,jsonb) to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('publicacoes','publicacoes',false,10485760,array['application/pdf']) on conflict(id) do nothing;
drop policy if exists "Publicações lê PDFs" on storage.objects;
drop policy if exists "Publicações envia PDFs" on storage.objects;
drop policy if exists "Publicações remove PDFs" on storage.objects;
create policy "Publicações lê PDFs" on storage.objects for select to authenticated using(bucket_id='publicacoes' and public.has_workspace_module(public.storage_workspace(name),'publicacoes'));
create policy "Publicações envia PDFs" on storage.objects for insert to authenticated with check(bucket_id='publicacoes' and public.can_write_module(public.storage_workspace(name),'publicacoes'));
create policy "Publicações remove PDFs" on storage.objects for delete to authenticated using(bucket_id='publicacoes' and public.can_write_module(public.storage_workspace(name),'publicacoes'));
commit;


-- Execute depois de publicacoes/migration.sql (ou use o supabase.sql completo atualizado).
-- Quadro de anúncios passa a ter acesso próprio; não libera a edição dos módulos de origem.
begin;

create or replace function public.set_member_access(target_workspace uuid,target_user uuid,new_modules text[],new_readonly text[]) returns boolean language plpgsql security definer set search_path=public as $$
  declare mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode alterar acessos'; end if;
    if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietário sempre tem acesso a tudo'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(new_modules) m where m in ('oradores','territorios','designacoes','publicacoes','quadro');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo (ou remova o integrante)'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(new_readonly,'{}')) r where r=any(mods);
    update public.workspace_members set modules=mods,readonly=ro where workspace_id=target_workspace and user_id=target_user;
    return found;
  end $$;

create or replace function public.create_workspace_invite_access(target_workspace uuid,invite_modules text[],invite_readonly text[]) returns uuid language plpgsql security definer set search_path=public as $$
  declare invite_token uuid; mods text[]; ro text[]; begin
    if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietário pode convidar pessoas'; end if;
    select coalesce(array_agg(distinct m),'{}') into mods from unnest(invite_modules) m where m in ('oradores','territorios','designacoes','publicacoes','quadro');
    if cardinality(mods)=0 then raise exception 'Escolha pelo menos um módulo'; end if;
    select coalesce(array_agg(distinct r),'{}') into ro from unnest(coalesce(invite_readonly,'{}')) r where r=any(mods);
    delete from public.workspace_invites where expires_at<now() or (created_by=auth.uid() and accepted_at is not null);
    insert into public.workspace_invites(workspace_id,created_by,modules,readonly) values(target_workspace,auth.uid(),mods,ro) returning token into invite_token; return invite_token;
  end $$;

create or replace function public.list_workspace_access(target_workspace uuid)
  returns table(user_id uuid,email text,role text,modules text[],readonly text[]) language sql security definer stable set search_path=public,auth as $$
    select m.user_id,u.email::text,m.role,
      case when m.role='owner' then array['oradores','territorios','designacoes','publicacoes','quadro'] else m.modules end,
      case when m.role='owner' then '{}'::text[] else m.readonly end
    from public.workspace_members m join auth.users u on u.id=m.user_id
    where m.workspace_id=target_workspace and public.is_workspace_member(target_workspace) order by m.role desc,u.email
  $$;

create or replace function public.set_workspace_modules(target_workspace uuid,new_modules text[])
returns boolean language plpgsql security definer set search_path=public as $$
begin
  perform 1 from public.workspaces where id=target_workspace for update;
  if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then
    raise exception 'Somente o proprietário pode escolher os módulos da congregação';
  end if;
  if new_modules is null or cardinality(new_modules)=0 or array_position(new_modules,null) is not null
    or not new_modules <@ array['oradores','territorios','designacoes','publicacoes','quadro']::text[] then
    raise exception 'Escolha pelo menos um módulo válido';
  end if;
  update public.workspaces set enabled_modules=array(select distinct unnest(new_modules)),modules_configured_at=now() where id=target_workspace;
  return found;
end $$;


-- A configuração existente é migrada apenas uma vez, preservando futuras escolhas de "Sem acesso".
alter table public.workspaces add column if not exists noticeboard_access_migrated_at timestamptz;
update public.workspace_members m set
  modules=array(select distinct unnest(m.modules||array['quadro']::text[])),
  readonly=case when exists(select 1 from unnest(m.modules) k where k in ('oradores','designacoes') and k=any(w.enabled_modules) and not k=any(m.readonly))
    then m.readonly else array(select distinct unnest(m.readonly||array['quadro']::text[])) end
from public.workspaces w where w.id=m.workspace_id and w.noticeboard_access_migrated_at is null
  and exists(select 1 from unnest(m.modules) k where k in ('oradores','designacoes') and k=any(w.enabled_modules))
  and not 'quadro'=any(m.modules);
update public.workspace_invites i set
  modules=array(select distinct unnest(i.modules||array['quadro']::text[])),
  readonly=case when exists(select 1 from unnest(i.modules) k where k in ('oradores','designacoes') and k=any(w.enabled_modules) and not k=any(i.readonly))
    then i.readonly else array(select distinct unnest(i.readonly||array['quadro']::text[])) end
from public.workspaces w where w.id=i.workspace_id and w.noticeboard_access_migrated_at is null and i.accepted_at is null
  and exists(select 1 from unnest(i.modules) k where k in ('oradores','designacoes') and k=any(w.enabled_modules))
  and not 'quadro'=any(i.modules);
update public.workspaces set
  enabled_modules=case when 'oradores'=any(enabled_modules) or 'designacoes'=any(enabled_modules)
    then array(select distinct unnest(enabled_modules||array['quadro']::text[])) else enabled_modules end,
  noticeboard_access_migrated_at=now()
where noticeboard_access_migrated_at is null;
alter table public.workspaces alter column noticeboard_access_migrated_at set default now();
alter table public.workspaces alter column enabled_modules set default array['oradores','territorios','designacoes','publicacoes','quadro']::text[];

-- Retorna exclusivamente os dados usados pelos PDFs, sem telefones, observações ou acesso de edição.
create or replace function public.get_workspace_noticeboard(target_workspace uuid)
returns jsonb language plpgsql security definer stable set search_path=public as $$
declare active_modules text[]; records jsonb;
begin
  if not public.has_workspace_module(target_workspace,'quadro') then raise exception 'Sem acesso ao Quadro de anúncios'; end if;
  select enabled_modules into active_modules from public.workspaces where id=target_workspace;
  select coalesce(jsonb_object_agg(collection,items),'{}'::jsonb) into records from (
    select collection,jsonb_agg(projected||jsonb_build_object('id',id)) as items from (
      select a.collection,a.id,
        case
          when a.collection in ('cong_pessoas','desig_pessoas','oradores') then jsonb_build_object('nome',a.data->'nome','ativo',a.data->'ativo','cong',a.data->'cong')
          when a.collection='config' and a.id='temas' then jsonb_build_object('overrides',a.data->'overrides')
          when a.collection='config' then jsonb_build_object('dia',a.data->'dia','dia2027',a.data->'dia2027','end',a.data->'end','hor',a.data->'hor')
          when a.collection='desig_config' then jsonb_build_object('diaMeio',a.data->'diaMeio','diaMeio2027',a.data->'diaMeio2027','diaFim',a.data->'diaFim','diaFim2027',a.data->'diaFim2027','quantidades',a.data->'quantidades','zoomSemanal',a.data->'zoomSemanal','campo',a.data->'campo')
          when a.collection='desig_reunioes' then jsonb_build_object('data',a.data->'data','tipo',a.data->'tipo','pessoas',a.data->'pessoas','semReuniao',a.data->'semReuniao','motivo',a.data->'motivo')
          when a.collection='desig_campo' then jsonb_build_object('data',a.data->'data','saidaId',a.data->'saidaId','hora',a.data->'hora','localId',a.data->'localId','dirigente',a.data->'dirigente','semSaida',a.data->'semSaida','recorrente',a.data->'recorrente','grupoId',a.data->'grupoId','grupoNome',a.data->'grupoNome','grupo',a.data->'grupo')
          else jsonb_build_object('data',a.data->'data','nome',a.data->'nome','congregacao',a.data->'congregacao','tema',a.data->'tema','temaNum',a.data->'temaNum','cantico',a.data->'cantico','canticoNum',a.data->'canticoNum','especial',a.data->'especial','especialTitulo',a.data->'especialTitulo','especialCor',a.data->'especialCor','semDiscurso',a.data->'semDiscurso','motivo',a.data->'motivo','semDiscursoCor',a.data->'semDiscursoCor','temImagens',a.data->'temImagens')
        end as projected
      from public.app_records a where a.workspace_id=target_workspace and (
        ('oradores'=any(active_modules) and (a.collection in ('oradores','programa','discursos') or (a.collection='config' and a.id in ('app','temas'))))
        or ('designacoes'=any(active_modules) and (a.collection in ('desig_reunioes','desig_pessoas','cong_pessoas','desig_campo') or (a.collection='desig_config' and a.id='app')))
      )
    ) visible_rows group by collection
  ) grouped;
  return jsonb_build_object('acesso',jsonb_build_object('oradores','oradores'=any(active_modules),'designacoes','designacoes'=any(active_modules)),'registros',records);
end $$;
revoke all on function public.get_workspace_noticeboard(uuid) from public,anon;
grant execute on function public.get_workspace_noticeboard(uuid) to authenticated;
commit;


-- Permite mostrar o nome da congregação antes do login, apenas para quem tem um convite válido.
-- Não retorna integrantes, permissões, e-mails ou outros dados da congregação.
begin;
create or replace function public.get_workspace_invite_name(invite_token uuid)
returns text language sql security definer stable set search_path=public as $$
  select w.name
  from public.workspace_invites i
  join public.workspaces w on w.id=i.workspace_id
  where i.token=invite_token and i.expires_at>now() and i.accepted_at is null
$$;
revoke all on function public.get_workspace_invite_name(uuid) from public;
grant execute on function public.get_workspace_invite_name(uuid) to anon,authenticated;
commit;

-- Controle de acesso as configuracoes.
begin;
alter table public.workspace_members add column if not exists can_configure boolean;
update public.workspace_members set can_configure=(role='owner' or exists(select 1 from unnest(modules) m where m<>'quadro' and not m=any(readonly))) where can_configure is null;
alter table public.workspace_members alter column can_configure set default false;
alter table public.workspace_members alter column can_configure set not null;
create or replace function public.can_configure_workspace(target uuid)
returns boolean language sql security definer stable set search_path=public as $$
 select exists(select 1 from public.workspace_members where workspace_id=target and user_id=auth.uid() and (role='owner' or can_configure))
$$;
create or replace function public.set_member_settings_access(target_workspace uuid,target_user uuid,allowed boolean)
returns boolean language plpgsql security definer set search_path=public as $$
begin
 perform 1 from public.workspaces where id=target_workspace for update;
 if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietario pode alterar acessos'; end if;
 if allowed is null then raise exception 'Informe a permissao'; end if;
 if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietario sempre pode configurar'; end if;
 update public.workspace_members set can_configure=allowed where workspace_id=target_workspace and user_id=target_user;
 return found;
end $$;
create or replace function public.guard_workspace_settings()
returns trigger language plpgsql security invoker set search_path=public as $$
begin
 if auth.uid() is not null then
  if TG_OP<>'INSERT' then
   if old.collection in ('config','desig_config','terr_tj_config','desig_pessoas') and not public.can_configure_workspace(old.workspace_id) then raise exception 'Sem permissao para editar configuracoes'; end if;
  end if;
  if TG_OP<>'DELETE' then
   if new.collection in ('config','desig_config','terr_tj_config','desig_pessoas') and not public.can_configure_workspace(new.workspace_id) then raise exception 'Sem permissao para editar configuracoes'; end if;
  end if;
 end if;
 if TG_OP='DELETE' then return old; end if;return new;
end $$;
drop trigger if exists app_records_settings_access on public.app_records;
create trigger app_records_settings_access before insert or update or delete on public.app_records for each row execute function public.guard_workspace_settings();
create or replace function public.set_workspace_display_name(target_workspace uuid,new_name text)
returns boolean language plpgsql security definer set search_path=public as $$
begin
 if not public.can_configure_workspace(target_workspace) then raise exception 'Sem permissao para editar configuracoes'; end if;
 if length(trim(new_name))<2 then raise exception 'Informe o nome da congregacao'; end if;
 update public.workspaces set name=trim(new_name) where id=target_workspace;return found;
end $$;
revoke all on function public.can_configure_workspace(uuid),public.set_member_settings_access(uuid,uuid,boolean),public.guard_workspace_settings() from public,anon;
grant execute on function public.can_configure_workspace(uuid),public.set_member_settings_access(uuid,uuid,boolean) to authenticated;
commit;

-- Execute depois de 20261201_01_configuracoes_acesso.sql.
begin;
alter table public.workspace_members add column if not exists can_view_config boolean not null default true;
create or replace function public.can_configure_workspace(target uuid)
returns boolean language sql security definer stable set search_path=public as $$
 select exists(select 1 from public.workspace_members where workspace_id=target and user_id=auth.uid() and (role='owner' or (can_view_config and can_configure)))
$$;
create or replace function public.set_member_settings_level(target_workspace uuid,target_user uuid,access_level text)
returns boolean language plpgsql security definer set search_path=public as $$
begin
 perform 1 from public.workspaces where id=target_workspace for update;
 if not exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid() and role='owner') then raise exception 'Apenas o proprietario pode alterar acessos'; end if;
 if access_level is null or access_level not in ('none','view','edit') then raise exception 'Acesso invalido'; end if;
 if exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=target_user and role='owner') then raise exception 'O proprietario sempre pode configurar'; end if;
 update public.workspace_members set can_view_config=access_level<>'none',can_configure=access_level='edit' where workspace_id=target_workspace and user_id=target_user;
 return found;
end $$;
revoke all on function public.set_member_settings_level(uuid,uuid,text) from public,anon;
grant execute on function public.set_member_settings_level(uuid,uuid,text) to authenticated;
commit;
