-- CARD-04: authorized card projection; keep token digest-only at rest.
create function app_private.get_class_card_document(target_institute_id uuid,target_card_id uuid,raw_token text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare c app_private.class_card_tokens%rowtype; info jsonb; today date; p_end date;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if raw_token is null or length(raw_token)<>64 or raw_token !~ '^[0-9a-f]{64}$' then raise exception 'Invalid token' using errcode='22023'; end if;
 select x.* into c from app_private.class_card_tokens x where x.institute_id=target_institute_id and x.id=target_card_id and x.token_digest=app_private.class_card_token_digest(raw_token);
 if not found then raise exception 'Card not found' using errcode='22023',detail='CARD_NOT_FOUND'; end if;
 select o.period_end,(clock_timestamp() at time zone i.timezone)::date into p_end,today from public.fee_obligations o join public.institutes i on i.id=o.institute_id where o.institute_id=target_institute_id and o.id=c.obligation_id;
 if app_private.class_card_status(c,today,p_end)<>'ACTIVE' then raise exception 'Card not active' using errcode='22023',detail='CARD_NOT_ACTIVE'; end if;
 info:=app_private.class_card_issuance_metadata(target_institute_id,c.obligation_id);
 if jsonb_array_length(info->'teacher_names')=0 then raise exception 'Teacher assignment required' using errcode='22023',detail='CARD_DOCUMENT_INCOMPLETE'; end if;
 return info||app_private.class_card_public_metadata(c,today,p_end);
end $$;
create function public.get_class_card_document(target_institute_id uuid,target_card_id uuid,raw_token text)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.get_class_card_document(target_institute_id,target_card_id,raw_token) $$;
revoke all on function app_private.get_class_card_document(uuid,uuid,text),public.get_class_card_document(uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.get_class_card_document(uuid,uuid,text),public.get_class_card_document(uuid,uuid,text) to authenticated;

-- Manual WhatsApp handoff: authorization and audit of explicit admin action only.
-- Does not assert external delivery, store raw QR, or expose the destination.
create function app_private.record_class_card_share(target_institute_id uuid,target_card_id uuid,raw_token text,target_request_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; info jsonb; rec public.student_notification_recipients%rowtype; prior jsonb; sid uuid;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if target_request_id is null then raise exception 'Request ID required' using errcode='22023'; end if;
 info:=app_private.get_class_card_document(target_institute_id,target_card_id,raw_token);
 sid:=(info->>'student_id')::uuid;
 select r.* into rec from public.student_notification_recipients r where r.institute_id=target_institute_id and r.student_id=sid and r.purpose='CARD' and r.channel='WHATSAPP' and r.active and r.permission_status in ('RECORDED','NOT_REQUIRED') and r.contact_verified_at is not null
 and ((r.recipient_type='STUDENT' and exists(select 1 from public.students s where s.institute_id=target_institute_id and s.id=sid and s.active and s.phone_e164=r.destination))
 or (r.recipient_type='GUARDIAN' and exists(select 1 from public.student_guardians l join public.guardians g on g.institute_id=l.institute_id and g.id=l.guardian_id where l.institute_id=target_institute_id and l.student_id=sid and l.guardian_id=r.guardian_id and l.active and g.active and g.phone_e164=r.destination)));
 if not found then raise exception 'Permitted WhatsApp recipient required' using errcode='22023',detail='CARD_RECIPIENT_UNAVAILABLE'; end if;
 select a.after_data into prior from public.audit_events a where a.institute_id=target_institute_id and a.action='CLASS_CARD_SHARE_AUTHORIZED' and a.after_data->>'request_id'=target_request_id::text limit 1;
 if found then
 if prior->>'card_id'<>target_card_id::text or prior->>'recipient_id'<>rec.id::text or prior->>'actor_membership_id'<>actor::text then raise exception 'Share request conflict' using errcode='22023'; end if;
 return jsonb_build_object('status','EXISTING','delivery_confirmed',false);
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'CLASS_CARD_SHARE_AUTHORIZED','class_card_tokens',target_card_id,null,jsonb_build_object('request_id',target_request_id,'card_id',target_card_id,'recipient_id',rec.id,'actor_membership_id',actor,'channel','WHATSAPP','delivery_confirmed',false));
 return jsonb_build_object('status','AUTHORIZED','delivery_confirmed',false);
end $$;
create function public.record_class_card_share(target_institute_id uuid,target_card_id uuid,raw_token text,target_request_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.record_class_card_share(target_institute_id,target_card_id,raw_token,target_request_id) $$;
revoke all on function app_private.record_class_card_share(uuid,uuid,text,uuid),public.record_class_card_share(uuid,uuid,text,uuid) from public,anon,authenticated;
grant execute on function app_private.record_class_card_share(uuid,uuid,text,uuid),public.record_class_card_share(uuid,uuid,text,uuid) to authenticated;
