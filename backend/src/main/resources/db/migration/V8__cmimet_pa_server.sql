-- Kur u vendos çmimi: ndryshimi i bërë pa server që arrin me vonesë nuk e kthen mbrapsht një çmim më të ri.
alter table products add column price_at timestamptz;
create function price_moment() returns trigger language plpgsql as $$
begin
  if new.sale_price is distinct from old.sale_price and new.price_at is not distinct from old.price_at then new.price_at := now(); end if;
  return new;
end $$;
create trigger price_moment before update of sale_price on products for each row execute function price_moment();
