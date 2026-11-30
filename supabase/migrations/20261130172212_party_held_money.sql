begin;

grant carrier_security to postgres;
grant create on schema public to carrier_security;

-- Match the Money register's custody balance and office scope exactly.
create function public.get_party_held_money(
  holder_id uuid,
  filters jsonb,
  page_offset integer default 0
) returns jsonb
language plpgsql stable security definer
set search_path = ''
as $$
declare
  scope jsonb := private.report_filter(filters);
  business uuid := (scope->>'business')::uuid;
  result jsonb;
begin
  if holder_id is null or page_offset is null or page_offset < 0
      or page_offset > 1000000 then
    raise exception 'INVALID_REPORT' using errcode = '22023';
  end if;

  with balances as (
    select f.trip_id,
           case when f.trip_id is null then f.vehicle_id end as standalone_vehicle_id,
           sum(f.value) as amount
    from private.report_facts(filters, false) f
    where f.metric = 'custody' and f.party_id = holder_id
    group by 1, 2
    having sum(f.value) <> 0
  ), records as (
    select b.*, t.trip_number, v.registration
    from balances b
    left join public.trips t on t.id = b.trip_id and t.business_id = business
    left join public.vehicles v
      on v.id = coalesce(t.vehicle_id, b.standalone_vehicle_id)
      and v.business_id = business
  ), page as (
    select * from records
    order by trip_number nulls last, trip_id, registration, standalone_vehicle_id
    limit 50 offset page_offset
  )
  select jsonb_build_object(
    'scope', scope->>'label',
    'as_of', scope->>'to',
    'total', coalesce((select sum(amount) from balances), 0)::numeric(38,2)::text,
    'has_more', (select count(*) from records) > page_offset + 50,
    'rows', coalesce((
      select jsonb_agg(jsonb_build_object(
        'trip_id', trip_id,
        'trip_number', trip_number,
        'registration', registration,
        'amount', amount::numeric(38,2)::text
      ) order by trip_number nulls last, trip_id, registration, standalone_vehicle_id)
      from page
    ), '[]'::jsonb)
  ) into result;
  return result;
end
$$;

alter function public.get_party_held_money(uuid,jsonb,integer) owner to carrier_security;
revoke all on function public.get_party_held_money(uuid,jsonb,integer) from public, anon, authenticated;
grant execute on function public.get_party_held_money(uuid,jsonb,integer) to authenticated;

revoke create on schema public from carrier_security;
revoke carrier_security from postgres;
commit;
