-- Bill corrections are append-only and have no effect on the order or payment.
create table public.order_bill_revisions (
  order_id uuid not null references public.orders(id) on delete cascade,
  revision integer not null check (revision >= 1),
  created_at timestamptz not null default now(),
  created_by uuid not null,
  reason text not null check (char_length(reason) between 1 and 500),
  items jsonb not null,
  subtotal_paise integer not null check (subtotal_paise >= 0),
  delivery_charge_paise integer not null check (delivery_charge_paise between 0 and 100000000),
  discount_paise integer not null check (discount_paise between 0 and 100000000),
  total_paise integer generated always as (subtotal_paise + delivery_charge_paise - discount_paise)
    stored check (total_paise between 0 and 100000000),
  primary key (order_id, revision)
);

create function koyas_private.prepare_order_bill_revision()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  line jsonb;
  subtotal bigint := 0;
  next_revision integer;
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception using errcode = '42501', message = 'Staff access is required.';
  end if;

  new.created_by := auth.uid();
  new.created_at := clock_timestamp();
  new.reason := btrim(new.reason);
  if new.reason is null or char_length(new.reason) not between 1 and 500 then
    raise exception using errcode = '22023', message = 'Enter a reason for the bill correction.';
  end if;
  if jsonb_typeof(new.items) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Enter at least one bill item.';
  end if;
  if jsonb_array_length(new.items) not between 1 and 200 then
    raise exception using errcode = '22023', message = 'Enter between 1 and 200 bill items.';
  end if;

  for line in select value from jsonb_array_elements(new.items) loop
    if jsonb_typeof(line) is distinct from 'object'
      or line - array['name', 'unit', 'quantity', 'unit_price_paise'] <> '{}'::jsonb
      or jsonb_typeof(line->'name') is distinct from 'string'
      or char_length(btrim(line->>'name')) not between 1 and 200
      or jsonb_typeof(line->'unit') is distinct from 'string'
      or char_length(btrim(line->>'unit')) not between 1 and 80
      or jsonb_typeof(line->'quantity') is distinct from 'number'
      or (line->>'quantity') !~ '^[1-9][0-9]{0,3}$'
      or jsonb_typeof(line->'unit_price_paise') is distinct from 'number'
      or (line->>'unit_price_paise') !~ '^[0-9]{1,9}$'
    then
      raise exception using errcode = '22023', message = 'Check the name, unit, quantity and rate of each bill item.';
    end if;
    if (line->>'unit_price_paise')::integer > 100000000 then
      raise exception using errcode = '22023', message = 'Check the rate of each bill item.';
    end if;
    subtotal := subtotal + (line->>'quantity')::bigint * (line->>'unit_price_paise')::bigint;
  end loop;
  if subtotal > 100000000
    or new.delivery_charge_paise is null
    or new.discount_paise is null
    or new.delivery_charge_paise not between 0 and 100000000
    or new.discount_paise not between 0 and 100000000
    or subtotal + new.delivery_charge_paise - new.discount_paise not between 0 and 100000000
  then
    raise exception using errcode = '22023', message = 'Check the corrected bill totals.';
  end if;

  new.subtotal_paise := subtotal::integer;

  -- Serialize corrections for this order. A stale editor must refresh before saving.
  perform 1 from public.orders where id = new.order_id for update;
  if not found then
    raise exception using errcode = '23503', message = 'This order is no longer available.';
  end if;
  select coalesce(max(revision), 0) + 1 into next_revision
  from public.order_bill_revisions where order_id = new.order_id;
  if new.revision is distinct from next_revision then
    raise exception using errcode = 'PT409', message = 'The bill has a newer revision. Reload it before editing.';
  end if;

  return new;
end;
$$;

create trigger prepare_order_bill_revision
before insert on public.order_bill_revisions
for each row execute function koyas_private.prepare_order_bill_revision();

revoke all on function koyas_private.prepare_order_bill_revision() from public, anon, authenticated;
revoke all on public.order_bill_revisions from public, anon, authenticated;
grant select on public.order_bill_revisions to authenticated;
grant insert (order_id, revision, reason, items, delivery_charge_paise, discount_paise)
  on public.order_bill_revisions to authenticated;

alter table public.order_bill_revisions enable row level security;

create policy "Verified staff can read bill revisions"
on public.order_bill_revisions for select to authenticated
using ((select public.is_admin()));

create policy "Verified staff can append bill revisions"
on public.order_bill_revisions for insert to authenticated
with check ((select public.is_admin()) and created_by = (select auth.uid()));
