grant carrier_security to postgres;
grant create on schema public to carrier_security;

create or replace function public.list_trips(search_text text default '',page_offset integer default 0,
 office_id uuid default null,vehicle_id uuid default null,trip_state text default null,
 date_from text default null,date_to text default null) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare actor public.staff_profiles; start_date date; end_date date; result jsonb; assigned uuid[];
begin
 actor:=private.current_staff();
 if actor.id is null then raise exception 'FORBIDDEN' using errcode='42501'; end if;
 if page_offset is null or page_offset<0 or search_text is null or length(search_text)>100
  or (trip_state is not null and trip_state not in ('DRAFT','DISPATCHED','ARRIVED','CANCELLED')) then raise exception 'INVALID_QUERY' using errcode='22023'; end if;
 if office_id is not null and not private.office_access(actor.business_id,office_id) then raise exception 'FORBIDDEN' using errcode='42501'; end if;
 if date_from is not null then start_date:=public.parse_business_date(date_from); end if;
 if date_to is not null then end_date:=public.parse_business_date(date_to); end if;
 if start_date>end_date then raise exception 'INVALID_DATE_RANGE' using errcode='22023'; end if;
 select coalesce(array_agg(o.id),'{}') into assigned from public.offices o join public.staff_offices a on a.office_id=o.id where a.staff_id=actor.id and o.archived_at is null;
 select coalesce(jsonb_agg(x.row_data order by x.created_at desc,x.id),'[]') into result from (
  select t.id,t.created_at,jsonb_build_object('id',t.id,'trip_number',t.trip_number,'state',t.state,'load_kind',t.load_kind,
   'registration',v.registration,'owner_name',t.owner_snapshot->>'display_name',
   'origin_name',o.name,'destination_name',d.name,'planned_dispatch_date',t.planned_dispatch_date,
   'dispatch_date',t.dispatch_date,'arrival_date',t.arrival_date,'return_of_trip_id',t.return_of_trip_id,
   'car_count',(select coalesce(sum(car_count),0) from public.consignments where trip_id=t.id and state<>'CANCELLED')) row_data
  from public.trips t join public.vehicles v on v.id=t.vehicle_id join public.offices o on o.id=t.origin_office_id join public.offices d on d.id=t.destination_office_id
  where t.business_id=actor.business_id and (actor.role='ADMIN' or t.origin_office_id=any(assigned) or t.destination_office_id=any(assigned))
   and (office_id is null or office_id in(t.origin_office_id,t.destination_office_id))
   and (list_trips.vehicle_id is null or t.vehicle_id=list_trips.vehicle_id) and (trip_state is null or t.state=trip_state)
   and (start_date is null or coalesce(t.dispatch_date,t.planned_dispatch_date)>=start_date)
   and (end_date is null or coalesce(t.dispatch_date,t.planned_dispatch_date)<=end_date)
   and (search_text='' or concat_ws(' ',t.trip_number,v.registration,t.owner_snapshot->>'display_name',o.name,d.name,
      t.planned_dispatch_date,t.dispatch_date,t.arrival_date) ilike '%'||search_text||'%'
    or exists(select 1 from public.consignments c join public.parties p on p.id=c.customer_id left join public.parties b on b.id=c.broker_id
     where c.trip_id=t.id and concat_ws(' ',p.display_name,p.code,b.display_name,b.code) ilike '%'||search_text||'%'))
   order by t.created_at desc,t.id limit 50 offset page_offset) x;
 return jsonb_build_object('scope',case when actor.role='ADMIN' then 'ALL_OFFICES' else 'ASSIGNED_OFFICES' end,'rows',result);
end $$;

revoke create on schema public from carrier_security;
revoke carrier_security from postgres;
