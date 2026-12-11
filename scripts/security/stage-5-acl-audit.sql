-- Security Stage 5: READ-ONLY ACL/RLS audit.
-- Safe to run as SELECT-only SQL. Contains no GRANT, REVOKE, DDL, or DML.

-- 1) Effective table privileges for browser and service roles.
select
  n.nspname as schema_name,
  c.relname as object_name,
  r.rolname as role_name,
  array_remove(array[
    case when has_table_privilege(r.oid,c.oid,'SELECT') then 'SELECT' end,
    case when has_table_privilege(r.oid,c.oid,'INSERT') then 'INSERT' end,
    case when has_table_privilege(r.oid,c.oid,'UPDATE') then 'UPDATE' end,
    case when has_table_privilege(r.oid,c.oid,'DELETE') then 'DELETE' end,
    case when has_table_privilege(r.oid,c.oid,'TRUNCATE') then 'TRUNCATE' end,
    case when has_table_privilege(r.oid,c.oid,'REFERENCES') then 'REFERENCES' end,
    case when has_table_privilege(r.oid,c.oid,'TRIGGER') then 'TRIGGER' end
  ], null) as effective_privileges,
  c.relrowsecurity as rls_enabled,
  c.relforcerowsecurity as rls_forced
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
cross join (values ('anon'),('authenticated'),('service_role')) as role_names(role_name)
join pg_roles r on r.rolname = role_names.role_name
where n.nspname = 'public' and c.relkind in ('r','p')
order by c.relname, r.rolname;

-- 2) RLS policies and their row predicates.
select schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
from pg_policies
where schemaname = 'public'
order by tablename, policyname;

-- 3) Explicit ACL entries on public tables and sequences.
select
  n.nspname as schema_name,
  c.relname as object_name,
  case when a.grantee = 0 then 'PUBLIC' else grantee.rolname end as grantee,
  a.privilege_type,
  a.is_grantable
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
cross join lateral aclexplode(c.relacl) a
left join pg_roles grantee on grantee.oid = a.grantee
where n.nspname = 'public' and c.relkind in ('r','p','S')
order by c.relname, grantee, a.privilege_type;

-- 4) Sequence privileges for browser roles.
select
  n.nspname as schema_name,
  c.relname as sequence_name,
  r.rolname as role_name,
  has_sequence_privilege(r.oid,c.oid,'USAGE') as can_use,
  has_sequence_privilege(r.oid,c.oid,'SELECT') as can_select,
  has_sequence_privilege(r.oid,c.oid,'UPDATE') as can_update
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
cross join (values ('anon'),('authenticated'),('service_role')) as role_names(role_name)
join pg_roles r on r.rolname = role_names.role_name
where n.nspname = 'public' and c.relkind = 'S'
order by c.relname, r.rolname;
