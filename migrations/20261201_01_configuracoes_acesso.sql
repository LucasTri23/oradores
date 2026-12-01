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
