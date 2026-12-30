-- Preserve the exact catalog ID on package-linked appointments, independent of future publication and title edits.
alter table public.vd_inquiries add column package_id text check(package_id is null or package_id ~ '^[a-z0-9_-]{2,100}$');
create policy vd_inquiries_public_no_package_link on public.vd_inquiries as restrictive for insert to anon with check(package_id is null);

create function public.vd_book_package_call(p_slot uuid,p_name text,p_email text,p_phone text,p_package_id text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare offer public.vd_public_packages%rowtype; appointment jsonb; label text;
begin
 if p_package_id is null or p_package_id !~ '^[a-z0-9_-]{2,100}$' then raise exception 'This package is no longer available';end if;
 select * into offer from public.vd_public_packages where id=p_package_id;
 if not found then raise exception 'This package is no longer available';end if;
 label:=offer.title;
 if nullif(btrim(offer.variant),'') is not null and position(lower(btrim(offer.variant)) in lower(label))=0 then
  label:=label||' · '||btrim(offer.variant);
 end if;
 appointment:=public.vd_book_call(p_slot,p_name,p_email,p_phone,left(label,160));
 update public.vd_inquiries set package_id=p_package_id
 where id=(select inquiry_id from public.vd_call_slots where id=p_slot);
 if not found then raise exception 'Unable to link appointment package';end if;
 return appointment||jsonb_build_object('package_id',p_package_id,'package_title',left(label,160));
end $$;
revoke all on function public.vd_book_package_call(uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.vd_book_package_call(uuid,text,text,text,text) to service_role;
