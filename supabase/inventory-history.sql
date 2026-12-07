-- Babi&Glow: historial financiero permanente del inventario.
-- Esta migración NO modifica products, sus datos, ni las cuentas actuales de la aplicación.
-- Crea una tabla independiente que conserva el último valor financiero de cada producto,
-- incluso después de eliminarlo del catálogo.
-- Ejecutar una sola vez (es segura para volver a ejecutar).

create table if not exists public.inventory_financial_history (
  product_id uuid primary key,
  product_name text not null,
  quantity integer not null default 0,
  sale_price numeric(12,2) not null default 0,
  purchase_price numeric(12,2) not null default 0,
  gross_total numeric(14,2) not null default 0,
  net_gain numeric(14,2) not null default 0,
  first_recorded_at timestamptz not null default now(),
  last_updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

alter table public.inventory_financial_history enable row level security;
grant select on public.inventory_financial_history to anon, authenticated;
revoke insert, update, delete on public.inventory_financial_history from anon, authenticated;

drop policy if exists "Read permanent inventory financial history" on public.inventory_financial_history;
create policy "Read permanent inventory financial history"
  on public.inventory_financial_history
  for select to anon, authenticated
  using (true);

create or replace function public.sync_inventory_financial_history()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    -- Conserva la última fotografía financiera; no elimina ni altera el producto histórico.
    update public.inventory_financial_history
       set deleted_at = now(), last_updated_at = now()
     where product_id = old.id;
    return old;
  end if;

  insert into public.inventory_financial_history (
    product_id, product_name, quantity, sale_price, purchase_price,
    gross_total, net_gain, first_recorded_at, last_updated_at, deleted_at
  ) values (
    new.id,
    new.name,
    coalesce(new.quantity, 0),
    coalesce(new.price, 0),
    coalesce(new.purchase_price, 0),
    coalesce(new.quantity, 0) * coalesce(new.price, 0),
    coalesce(new.quantity, 0) * (coalesce(new.price, 0) - coalesce(new.purchase_price, 0)),
    now(), now(), null
  )
  on conflict (product_id) do update set
    product_name = excluded.product_name,
    quantity = excluded.quantity,
    sale_price = excluded.sale_price,
    purchase_price = excluded.purchase_price,
    gross_total = excluded.gross_total,
    net_gain = excluded.net_gain,
    last_updated_at = now(),
    deleted_at = null;

  return new;
end;
$$;

revoke all on function public.sync_inventory_financial_history() from public, anon, authenticated;

drop trigger if exists products_sync_financial_history on public.products;
create trigger products_sync_financial_history
after insert or update or delete on public.products
for each row execute function public.sync_inventory_financial_history();

-- Punto de partida: fotografía de los productos que existen al instalar esta migración.
-- ON CONFLICT DO NOTHING evita sobrescribir un historial que ya se haya comenzado a acumular.
insert into public.inventory_financial_history (
  product_id, product_name, quantity, sale_price, purchase_price,
  gross_total, net_gain, first_recorded_at, last_updated_at, deleted_at
)
select
  p.id,
  p.name,
  coalesce(p.quantity, 0),
  coalesce(p.price, 0),
  coalesce(p.purchase_price, 0),
  coalesce(p.quantity, 0) * coalesce(p.price, 0),
  coalesce(p.quantity, 0) * (coalesce(p.price, 0) - coalesce(p.purchase_price, 0)),
  now(), now(), null
from public.products p
on conflict (product_id) do nothing;

comment on table public.inventory_financial_history is
  'Fotografía financiera permanente por producto. Conserva el último valor al eliminarlo del catálogo; el punto de partida es la fecha de instalación de esta migración.';
