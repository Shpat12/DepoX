-- Logoja e marketit që del në krye të faturës: PNG e vogël bardhë e zi, base64.
alter table businesses add column logo text check (length(logo) <= 140000);
grant update (logo) on businesses to app_tenant;
