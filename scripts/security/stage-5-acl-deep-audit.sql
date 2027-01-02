-- Security Stage 5: supplementary READ-ONLY privilege audit.
-- Run only as a read-only catalog inspection. No GRANT/REVOKE/DDL/DML.

-- 1) Role memberships and inherited privileges relevant to browser roles.
select
  member_role.rolname as member_role,
  granted_role.rolname as granted_role,
  m.admin_option
from pg_auth_members m
join pg_roles member_role on member_role.oid = m.member
join pg_roles granted_role on granted_role.oid = m.roleid
where member_role.rolname in ('anon', 'authenticated', 'service_role')
   or granted_role.rolname in ('anon', 'authenticated', 'service_role')
order by member_role.rolname, granted_role.rolname;

-- 2) Default privileges that may re-grant access to future objects.
select
  owner_role.rolname as owner_role,
  n.nspname as schema_name,
  d.defaclobjtype as object_type,
  case when acl.grantee = 0 then 'PUBLIC' else grantee_role.rolname end as grantee,
  acl.privilege_type,
  acl.is_grantable
from pg_default_acl d
join pg_roles owner_role on owner_role.oid = d.defaclrole
left join pg_namespace n on n.oid = d.defaclnamespace
cross join lateral aclexplode(d.defaclacl) acl
left join pg_roles grantee_role on grantee_role.oid = acl.grantee
where n.nspname = 'public'
   or d.defaclnamespace = 0
order by owner_role.rolname, schema_name, object_type, grantee, acl.privilege_type;

-- 3) Function/procedure EXECUTE privileges and SECURITY DEFINER inventory.
select
  n.nspname as schema_name,
  p.proname as routine_name,
  pg_get_function_identity_arguments(p.oid) as identity_arguments,
  case p.prokind when 'p' then 'PROCEDURE' else 'FUNCTION' end as routine_type,
  p.prosecdef as security_definer,
  p.provolatile as volatility,
  case when acl.grantee = 0 then 'PUBLIC' else grantee_role.rolname end as grantee,
  acl.privilege_type,
  acl.is_grantable
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
left join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) acl on true
left join pg_roles grantee_role on grantee_role.oid = acl.grantee
where n.nspname = 'public'
order by p.proname, identity_arguments, grantee, acl.privilege_type;

-- 4) Views and their security mode (where supported by this PostgreSQL version).
select
  schemaname,
  viewname,
  viewowner,
  definition
from pg_views
where schemaname = 'public'
order by viewname;

-- 5) Sequences and their owning table/column dependency.
select
  seq_ns.nspname as sequence_schema,
  seq.relname as sequence_name,
  tbl_ns.nspname as table_schema,
  tbl.relname as table_name,
  att.attname as column_name,
  dep.deptype
from pg_class seq
join pg_namespace seq_ns on seq_ns.oid = seq.relnamespace
left join pg_depend dep
  on dep.classid = 'pg_class'::regclass
 and dep.objid = seq.oid
 and dep.refclassid = 'pg_class'::regclass
 and dep.deptype in ('a','i')
left join pg_class tbl on tbl.oid = dep.refobjid
left join pg_namespace tbl_ns on tbl_ns.oid = tbl.relnamespace
left join pg_attribute att
  on att.attrelid = tbl.oid
 and att.attnum = dep.refobjsubid
where seq_ns.nspname = 'public'
  and seq.relkind = 'S'
order by seq.relname;
