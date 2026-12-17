-- INS-03: owner-managed profile and document branding; no provider activation.
-- Private fixed-size RGB raster and optimistic revision; existing branding columns
-- are canonical, notification_preferences remains owned by MSG.
create table app_private.institute_document_settings (
 institute_id uuid primary key references public.institutes(id) on delete restrict,
 revision integer not null check(revision between 1 and 999999999),
 logo_rgb text check(logo_rgb is null or (length(logo_rgb)=6144 and logo_rgb ~ '^[0-9a-f]{6144}$')),
 updated_at timestamptz not null default clock_timestamp()
);
alter table app_private.institute_document_settings enable row level security;
revoke all on app_private.institute_document_settings from public,anon,authenticated;
create function app_private.default_document_branding() returns jsonb language sql immutable set search_path='' as $$
 select '{"subtitle":null,"accent_color":"#142d45","show_address":false,"show_logo":false}'::jsonb
$$;
create function app_private.valid_document_branding(b jsonb) returns boolean language sql immutable set search_path='' as $$
 select coalesce(jsonb_typeof(b)='object' and b ?& array['subtitle','accent_color','show_address','show_logo']
 and (b-array['subtitle','accent_color','show_address','show_logo'])='{}'::jsonb
 and (b->'subtitle'='null'::jsonb or (jsonb_typeof(b->'subtitle')='string' and length(b->>'subtitle') between 1 and 80 and b->>'subtitle'=btrim(b->>'subtitle') and b->>'subtitle' !~ '[[:cntrl:]]'))
 and jsonb_typeof(b->'accent_color')='string' and b->>'accent_color' ~ '^#[0-9a-f]{6}$'
 and jsonb_typeof(b->'show_address')='boolean' and jsonb_typeof(b->'show_logo')='boolean',false)
$$;
revoke all on function app_private.default_document_branding(),app_private.valid_document_branding(jsonb) from public,anon,authenticated;
create function app_private.institute_settings_json(i uuid) returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('institute_id',x.id,'institute_code',x.institute_code,'name',x.name,'address',x.address,'timezone',x.timezone,
 'revision',coalesce(s.revision,0),'logo_rgb',s.logo_rgb,
 'receipt_branding',coalesce(x.receipt_branding->'document_v1',app_private.default_document_branding()),
 'card_branding',coalesce(x.card_branding->'document_v1',app_private.default_document_branding()),
 'notification_preferences',app_private.resolve_notification_preferences(i))
 from public.institutes x left join app_private.institute_document_settings s on s.institute_id=x.id where x.id=i
$$;
revoke all on function app_private.institute_settings_json(uuid) from public,anon,authenticated;
create function app_private.get_institute_settings(target_institute_id uuid) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
begin
 perform app_private.lock_people_actor(target_institute_id,'INSTITUTE_SETTINGS');
 return app_private.institute_settings_json(target_institute_id);
end $$;
create function public.get_institute_settings(target_institute_id uuid) returns jsonb
language sql volatile security invoker set search_path='' as $$ select app_private.get_institute_settings(target_institute_id) $$;
create function app_private.set_institute_settings(target_institute_id uuid,expected_revision integer,profile_name text,profile_address text,receipt_brand jsonb,card_brand jsonb,logo_rgb text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; prior jsonb; after_settings jsonb; v integer; nm text:=btrim(profile_name); addr text:=btrim(profile_address);
begin
 actor:=app_private.lock_people_actor(target_institute_id,'INSTITUTE_SETTINGS');
 if expected_revision is null or expected_revision not between 0 and 999999999 or nm is null or length(nm) not between 1 and 150 or nm ~ '[[:cntrl:]]'
 or addr is null or length(addr) not between 1 and 300 or addr ~ '[[:cntrl:]]'
 or not app_private.valid_document_branding(receipt_brand) or not app_private.valid_document_branding(card_brand)
 or (logo_rgb is not null and (length(logo_rgb)<>6144 or logo_rgb !~ '^[0-9a-f]{6144}$'))
 or (logo_rgb is null and ((receipt_brand->>'show_logo')::boolean or (card_brand->>'show_logo')::boolean)) then
 raise exception 'Invalid institute settings' using errcode='22023',detail='INVALID_INSTITUTE_SETTINGS'; end if;
 prior:=app_private.institute_settings_json(target_institute_id);
 v:=(prior->>'revision')::integer;
 if expected_revision<>v then return jsonb_build_object('status','VERSION_CHANGED','settings',prior); end if;
 if prior->>'name'=nm and prior->>'address'=addr and prior->'receipt_branding'=receipt_brand and prior->'card_branding'=card_brand and prior->>'logo_rgb' is not distinct from logo_rgb then
 return jsonb_build_object('status','NO_CHANGE','settings',prior); end if;
 if v=999999999 then raise exception 'Settings revision exhausted' using errcode='22023'; end if;
 -- Preserve existing unrelated branding namespaces; reject incompatible legacy shapes.
 if exists(select 1 from public.institutes i where i.id=target_institute_id and ((i.receipt_branding is not null and jsonb_typeof(i.receipt_branding)<>'object') or (i.card_branding is not null and jsonb_typeof(i.card_branding)<>'object'))) then raise exception 'Legacy branding requires review' using errcode='22023'; end if;
 update public.institutes i set name=nm,address=addr,receipt_branding=jsonb_set(coalesce(i.receipt_branding,'{}'),array['document_v1'],receipt_brand,true),
 card_branding=jsonb_set(coalesce(i.card_branding,'{}'),array['document_v1'],card_brand,true),updated_at=clock_timestamp() where i.id=target_institute_id;
 insert into app_private.institute_document_settings(institute_id,revision,logo_rgb) values(target_institute_id,v+1,logo_rgb)
 on conflict(institute_id) do update set revision=excluded.revision,logo_rgb=excluded.logo_rgb,updated_at=clock_timestamp();
 after_settings:=app_private.institute_settings_json(target_institute_id);
 -- Do not store raw pixels or duplicate notification settings in audits.
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'SET_INSTITUTE_SETTINGS','institutes',target_institute_id,
 (prior-array['logo_rgb','notification_preferences'])||jsonb_build_object('logo_sha256',encode(sha256(convert_to(prior->>'logo_rgb','UTF8')),'hex')),
 (after_settings-array['logo_rgb','notification_preferences'])||jsonb_build_object('logo_sha256',encode(sha256(convert_to(after_settings->>'logo_rgb','UTF8')),'hex')));
 return jsonb_build_object('status','UPDATED','settings',after_settings);
end $$;
create function public.set_institute_settings(target_institute_id uuid,expected_revision integer,profile_name text,profile_address text,receipt_brand jsonb,card_brand jsonb,logo_rgb text)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.set_institute_settings(target_institute_id,expected_revision,profile_name,profile_address,receipt_brand,card_brand,logo_rgb) $$;
revoke all on function app_private.get_institute_settings(uuid),public.get_institute_settings(uuid),app_private.set_institute_settings(uuid,integer,text,text,jsonb,jsonb,text),public.set_institute_settings(uuid,integer,text,text,jsonb,jsonb,text) from public,anon,authenticated;
grant execute on function app_private.get_institute_settings(uuid),public.get_institute_settings(uuid),app_private.set_institute_settings(uuid,integer,text,text,jsonb,jsonb,text),public.set_institute_settings(uuid,integer,text,text,jsonb,jsonb,text) to authenticated;

-- Narrow document projection, accessible only to live PAYMENT_RECORD callers.
-- Address/logo exposed only when explicitly opted in by the owner.
create function app_private.get_document_branding(target_institute_id uuid,document_kind text) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare p jsonb; b jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if document_kind is null or document_kind not in ('RECEIPT','CARD') then raise exception 'Invalid document kind' using errcode='22023'; end if;
 p:=app_private.institute_settings_json(target_institute_id);
 b:=p->(case when document_kind='RECEIPT' then 'receipt_branding' else 'card_branding' end);
 if not app_private.valid_document_branding(b) then raise exception 'Invalid saved branding' using errcode='22023'; end if;
 return jsonb_build_object('institute_name',p->>'name','subtitle',b->'subtitle','accent_color',b->>'accent_color',
 'display_address',case when (b->>'show_address')::boolean then p->>'address' end,
 'logo_rgb',case when (b->>'show_logo')::boolean then p->>'logo_rgb' end,'revision',p->'revision');
end $$;
revoke all on function app_private.get_document_branding(uuid,text) from public,anon,authenticated;
grant execute on function app_private.get_document_branding(uuid,text) to authenticated;

-- PAY-05.2: minimized, read-only receipt document projection.
create or replace function public.get_payment_receipt_document(target_institute_id uuid,target_transaction_id uuid default null,target_receipt_number text default null)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare detail jsonb; tx jsonb; inst jsonb; items jsonb; total numeric; tz text;
begin
 detail:=public.get_payment_details(target_institute_id,target_transaction_id,target_receipt_number);
 tx:=detail->'transaction'; tz:=detail->>'timezone';
 select jsonb_build_object('name',i.name,'code',i.institute_code) into inst
 from public.institutes i where i.id=target_institute_id;
 if inst is null then raise exception 'Institute unavailable' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('class_name',a->>'class_name','class_code',a->>'class_code',
 'period_start',a->>'period_start','period_end_inclusive',((a->>'period_end')::date-1)::text,
 'amount',to_char((a->>'amount')::numeric,'FM999999999990.00')) order by ord),'[]'::jsonb),
 coalesce(sum((a->>'amount')::numeric),0) into items,total
 from jsonb_array_elements(detail->'allocations') with ordinality as x(a,ord);
 if total is distinct from (tx->>'amount')::numeric or total<=0
 or jsonb_array_length(items) not between 1 and 50 or tx->>'currency' is distinct from 'LKR'
 or tx->>'method' is distinct from 'CASH' then
 raise exception 'Receipt ledger inconsistent' using errcode='55000',detail='RECEIPT_LEDGER_INCONSISTENT';
 end if;
 return jsonb_build_object('schema_version',1,'receipt_number',tx->>'receipt_number',
 'institute',inst,'student',jsonb_build_object('name',detail->'student'->>'student_name','code',detail->'student'->>'student_code'),
 'payment',jsonb_build_object('amount',to_char(total,'FM999999999990.00'),'currency','LKR','method','CASH',
 'collected_at_local',to_char((tx->>'collected_at')::timestamptz at time zone tz,'YYYY-MM-DD HH24:MI:SS'),'timezone',tz),
 'allocations',items,'directory_names','CURRENT','branding',app_private.get_document_branding(target_institute_id,'RECEIPT'));
end $$;

-- CARD-04: authorized card projection; keep token digest-only at rest.
create or replace function app_private.get_class_card_document(target_institute_id uuid,target_card_id uuid,raw_token text)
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
 return info||app_private.class_card_public_metadata(c,today,p_end)||jsonb_build_object('branding',app_private.get_document_branding(target_institute_id,'CARD'));
end $$;
