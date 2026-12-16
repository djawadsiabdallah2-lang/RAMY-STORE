
-- RAMY STORE DATABASE

create extension if not exists pgcrypto;

-- جدول المديرين
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  is_admin boolean not null default false
);

-- جدول المنتجات
create table public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  description text default '',
  price numeric(12,2) not null check (price > 0),
  image_url text not null,
  image_path text,
  created_at timestamptz default now()
);

-- جدول الطلبات
create table public.orders (
  id uuid primary key default gen_random_uuid(),
  first_name text not null,
  last_name text not null,
  email text not null,
  phone text not null,
  wilaya text not null,
  city text not null,
  address text not null,
  items jsonb not null,
  total numeric(12,2) not null default 0,
  status text not null default 'جديد',
  created_at timestamptz default now(),
  constraint valid_order_status check (
    status in ('جديد','قيد المعالجة','تم الشحن','مكتمل','ملغى')
  )
);

-- حساب المجموع من أسعار قاعدة البيانات نفسها
-- وليس من الأسعار التي يرسلها المتصفح
create or replace function public.prepare_order()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  item jsonb;
  product_row public.products%rowtype;
  qty integer;
  calculated_total numeric := 0;
  clean_items jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(new.items) <> 'array'
     or jsonb_array_length(new.items) = 0 then
    raise exception 'Invalid order items';
  end if;

  for item in select value from jsonb_array_elements(new.items)
  loop
    qty := (item->>'quantity')::integer;

    if qty < 1 or qty > 100 then
      raise exception 'Invalid quantity';
    end if;

    select * into product_row
    from public.products
    where id = (item->>'product_id')::uuid;

    if not found then
      raise exception 'Product not found';
    end if;

    calculated_total := calculated_total + product_row.price * qty;

    clean_items := clean_items || jsonb_build_array(
      jsonb_build_object(
        'product_id', product_row.id,
        'name', product_row.name,
        'price', product_row.price,
        'quantity', qty
      )
    );
  end loop;

  new.items := clean_items;
  new.total := calculated_total;
  new.status := 'جديد';

  return new;
end;
$$;

create trigger order_calculate_total
before insert on public.orders
for each row execute function public.prepare_order();

-- تفعيل الحماية
alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.orders enable row level security;

-- عرض المنتجات للجميع
create policy "Public can view products"
on public.products for select
using (true);

-- المدير فقط يدير المنتجات
create policy "Admin inserts products"
on public.products for insert
with check (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

create policy "Admin updates products"
on public.products for update
using (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
)
with check (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

create policy "Admin deletes products"
on public.products for delete
using (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

-- استقبال الطلبات
create policy "Customers can place orders"
on public.orders for insert
with check (status = 'جديد');

-- المدير يشاهد الطلبات
create policy "Admin views orders"
on public.orders for select
using (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

-- المدير يحدّث حالة الطلبات
create policy "Admin updates orders"
on public.orders for update
using (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
)
with check (
  exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

-- المستخدم يشاهد ملفه الشخصي فقط
create policy "Users view own profile"
on public.profiles for select
using (id = auth.uid());

-- إنشاء مساحة صور المنتجات
insert into storage.buckets (id, name, public)
values ('products', 'products', true)
on conflict (id) do update set public = true;

-- السماح بعرض صور المنتجات
create policy "Public product images"
on storage.objects for select
using (bucket_id = 'products');

-- السماح للمدير برفع الصور
create policy "Admin uploads product images"
on storage.objects for insert
with check (
  bucket_id = 'products'
  and exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

create policy "Admin updates product images"
on storage.objects for update
using (
  bucket_id = 'products'
  and exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

create policy "Admin deletes product images"
on storage.objects for delete
using (
  bucket_id = 'products'
  and exists (
    select 1 from public.profiles
    where id = auth.uid() and is_admin = true
  )
);

