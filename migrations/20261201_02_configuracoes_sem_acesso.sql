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
