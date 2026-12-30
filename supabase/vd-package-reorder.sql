create or replace function vd_private.vd_reorder_packages(p_ids text[])
returns void
language plpgsql
security definer
set search_path to ''
as $function$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'aal','') not in ('aal1','aal2')
    or coalesce(public.vd_staff_role(),'') not in ('owner','manager')
 then raise exception 'Manager permission required'; end if;
 perform pg_advisory_xact_lock(183741,5);
 if p_ids is null or cardinality(p_ids)<>(select count(*) from public.vd_admin_records where kind='package')
  or cardinality(p_ids)<>(select count(distinct id) from unnest(p_ids) id)
  or exists(select 1 from unnest(p_ids) x where not exists(select 1 from public.vd_admin_records where kind='package' and record_id=x)) then raise exception 'Package list changed; reload and try again'; end if;
 update public.vd_admin_records p set body=jsonb_set(body,'{sortOrder}',to_jsonb((x.ord-1)::integer),true)
 from unnest(p_ids) with ordinality x(id,ord) where p.kind='package' and p.record_id=x.id;
end $function$;
