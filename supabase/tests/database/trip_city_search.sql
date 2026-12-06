begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(6);

insert into public.businesses (id, name)
values ('a0000000-0000-0000-0000-000000000001', 'Synthetic transport');
insert into public.offices (id, business_id, code, name)
select id, 'a0000000-0000-0000-0000-000000000001', code, name
from (values
  ('a0000000-0000-0000-0000-000000000011'::uuid, 'HMA', 'Karachi'),
  ('a0000000-0000-0000-0000-000000000012'::uuid, 'HMB', 'Islamabad'),
  ('a0000000-0000-0000-0000-000000000013'::uuid, 'HMC', 'Third office')
) offices(id, code, name);

insert into auth.users (id)
values ('a0000000-0000-0000-0000-000000000020'), ('a0000000-0000-0000-0000-000000000021');
insert into auth.sessions (id, user_id)
values
  ('a0000000-0000-0000-0000-000000000022', 'a0000000-0000-0000-0000-000000000020'),
  ('a0000000-0000-0000-0000-000000000023', 'a0000000-0000-0000-0000-000000000021');
insert into public.staff_profiles (id, business_id, auth_user_id, username, display_name, role, must_change_password)
values
  ('a0000000-0000-0000-0000-000000000024', 'a0000000-0000-0000-0000-000000000001',
   'a0000000-0000-0000-0000-000000000020', 'hm.staff', 'Synthetic staff', 'STAFF', false),
  ('a0000000-0000-0000-0000-000000000025', 'a0000000-0000-0000-0000-000000000001',
   'a0000000-0000-0000-0000-000000000021', 'hm.admin', 'Synthetic admin', 'ADMIN', false);
insert into public.staff_offices (business_id, staff_id, office_id)
values ('a0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000024',
        'a0000000-0000-0000-0000-000000000011');

insert into public.parties (id, business_id, code, display_name)
select id, 'a0000000-0000-0000-0000-000000000001', code, name
from (values
  ('a0000000-0000-0000-0000-000000000030'::uuid, 'DRIVER', 'Synthetic driver'),
  ('a0000000-0000-0000-0000-000000000031'::uuid, 'CUSTOMER', 'Synthetic customer'),
  ('a0000000-0000-0000-0000-000000000032'::uuid, 'OWNER', 'Synthetic owner')
) parties(id, code, name);
insert into public.party_roles (business_id, party_id, role)
select 'a0000000-0000-0000-0000-000000000001', id, code
from public.parties where business_id = 'a0000000-0000-0000-0000-000000000001';
insert into public.vehicles (id, business_id, registration, current_owner_id)
values ('a0000000-0000-0000-0000-000000000040', 'a0000000-0000-0000-0000-000000000001',
        'SYNTHETIC-HM', 'a0000000-0000-0000-0000-000000000032');
insert into public.trips (id, business_id, trip_number, vehicle_id, origin_office_id,
                          destination_office_id, owner_id, owner_snapshot, load_kind, planned_dispatch_date)
select id, 'a0000000-0000-0000-0000-000000000001', number, 'a0000000-0000-0000-0000-000000000040',
       origin, dest, 'a0000000-0000-0000-0000-000000000032', '{"display_name":"Synthetic owner"}', 'LOADED', '2026-11-25'::date
from (values
  ('a0000000-0000-0000-0000-000000000050'::uuid, 'TRP-000001',
   'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000011'::uuid),
  ('a0000000-0000-0000-0000-000000000051'::uuid, 'HM-HIDDEN',
   'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000013'::uuid)
) trips(id, number, origin, dest);

select set_config('request.jwt.claims','{"sub":"a0000000-0000-0000-0000-000000000020","session_id":"a0000000-0000-0000-0000-000000000022","staff_revision":1}',true);
set local role authenticated;
select is(public.list_trips('raCHI')->'rows'->0->>'trip_number','TRP-000001','Origin city supports case-insensitive partial matching');
select is(jsonb_array_length(public.list_trips('ISLAMabad')->'rows'),1,'Destination city matches only the assigned trip');
select is(public.list_trips('Islamabad')->'rows'->0->>'trip_number','TRP-000001','Destination city finds the expected trip');
select is(public.list_trips('Peshawar')->'rows','[]'::jsonb,'Unrelated city finds no trips');
select is(jsonb_array_length(public.list_trips('SYNTHETIC-HM')->'rows'),1,'Registration search remains scoped');
select is(jsonb_array_length(public.list_trips('2026-11-25')->'rows'),1,'Trip dates are searchable');
reset role;
select * from finish();
rollback;
