begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

select ok(not has_function_privilege('anon', 'public.get_party_held_money(uuid,jsonb,integer)', 'EXECUTE'),
  'Anonymous callers cannot read held money');
select ok(not has_schema_privilege('carrier_security', 'public', 'CREATE')
  and not pg_has_role('postgres', 'carrier_security', 'SET'),
  'Migration-only privileges were revoked');

insert into public.businesses (id, name)
values ('a0000000-0000-0000-0000-000000000001', 'Synthetic transport');
insert into public.offices (id, business_id, code, name)
select id, 'a0000000-0000-0000-0000-000000000001', code, name
from (values
  ('a0000000-0000-0000-0000-000000000011'::uuid, 'HMA', 'Assigned office'),
  ('a0000000-0000-0000-0000-000000000012'::uuid, 'HMB', 'Second office'),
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
                          destination_office_id, owner_id, owner_snapshot, load_kind)
select id, 'a0000000-0000-0000-0000-000000000001', number, 'a0000000-0000-0000-0000-000000000040',
       origin, dest, 'a0000000-0000-0000-0000-000000000032', '{"display_name":"Synthetic owner"}', 'LOADED'
from (values
  ('a0000000-0000-0000-0000-000000000050'::uuid, 'HM-VISIBLE',
   'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000011'::uuid),
  ('a0000000-0000-0000-0000-000000000051'::uuid, 'HM-HIDDEN',
   'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000013'::uuid)
) trips(id, number, origin, dest);

with events as (
  insert into public.financial_events (business_id, kind, effective_date, actor_id, office_id,
                                       trip_id, vehicle_id, amount, request_id)
  select 'a0000000-0000-0000-0000-000000000001', 'ADVANCE', day,
         'a0000000-0000-0000-0000-000000000025', office, trip,
         'a0000000-0000-0000-0000-000000000040', amount, gen_random_uuid()
  from (values
    ('2026-11-08'::date, 'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000050'::uuid, 1250.01),
    ('2026-11-09'::date, 'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000051'::uuid, 300.02),
    ('2026-10-15'::date, 'a0000000-0000-0000-0000-000000000011'::uuid, null::uuid, 100.04),
    ('2026-12-05'::date, 'a0000000-0000-0000-0000-000000000012'::uuid, 'a0000000-0000-0000-0000-000000000050'::uuid, 90.00)
  ) e(day, office, trip, amount)
  returning *
)
insert into public.journal_lines (business_id, event_id, party_id, office_id,
                                  vehicle_id, trip_id, account_purpose, signed_amount)
select e.business_id, e.id, line.party, e.office_id, e.vehicle_id, e.trip_id,
       line.purpose, e.amount * line.sign
from events e cross join (values
  ('a0000000-0000-0000-0000-000000000030'::uuid, 'CUSTODY_RECEIVABLE', 1),
  ('a0000000-0000-0000-0000-000000000031'::uuid, 'CUSTOMER_ADVANCE_CREDIT', -1)
) line(party, purpose, sign);

select set_config('test.held_money_filters', '{"from":"2026-11-01","to":"2026-11-30"}', true);
select set_config('request.jwt.claims', '{}', true);
set local role authenticated;
select throws_ok($$select public.get_party_held_money('a0000000-0000-0000-0000-000000000030',
  current_setting('test.held_money_filters')::jsonb)$$, '42501', 'FORBIDDEN',
  'A live staff session is required');

select set_config('request.jwt.claims', '{"sub":"a0000000-0000-0000-0000-000000000020","session_id":"a0000000-0000-0000-0000-000000000022","staff_revision":1}', true);
select set_config('test.held_money_report', public.get_party_held_money('a0000000-0000-0000-0000-000000000030',
  current_setting('test.held_money_filters')::jsonb)::text, true);
select is(current_setting('test.held_money_report')::jsonb->>'total', '1350.05',
  'Driver includes authorized trip and opening balance through period end');
select is(current_setting('test.held_money_report')::jsonb #>> '{rows,0,trip_number}', 'HM-VISIBLE',
  'Destination staff can trace the permitted trip');
select ok(current_setting('test.held_money_report')::jsonb #> '{rows,1,trip_id}' = 'null'::jsonb
  and current_setting('test.held_money_report')::jsonb #>> '{rows,1,amount}' = '100.04',
  'Standalone money is shown without a made-up trip');
select ok(position('HM-HIDDEN' in current_setting('test.held_money_report')) = 0,
  'Another office trip is absent even for the same driver');
select is((select row #>> '{values,custody}' from jsonb_array_elements(
  public.get_scoped_report('CLAIMS', current_setting('test.held_money_filters')::jsonb)->'rows') row
  where row->>'id' = 'a0000000-0000-0000-0000-000000000030'), '1350.05',
  'Breakdown reconciles exactly to the party balance');
select is(public.get_party_held_money('a0000000-0000-0000-0000-000000000031',
  current_setting('test.held_money_filters')::jsonb)->>'total', '0.00',
  'Customer credit is separate from custody');

select set_config('request.jwt.claims', '{"sub":"a0000000-0000-0000-0000-000000000021","session_id":"a0000000-0000-0000-0000-000000000023","staff_revision":1}', true);
select is(public.get_party_held_money('a0000000-0000-0000-0000-000000000030',
  current_setting('test.held_money_filters')::jsonb, 1)->>'total', '1650.07',
  'Admin total includes every office and does not depend on the page');
reset role;
select * from finish();
rollback;
