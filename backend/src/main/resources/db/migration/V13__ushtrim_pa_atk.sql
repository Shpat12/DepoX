-- «Ushtrim, pa ATK»: kuponi krijohet, nënshkruhet dhe printohet me «PROVË», por nuk i dërgohet askujt.
alter table businesses drop constraint businesses_fiscal_mode_check, add constraint businesses_fiscal_mode_check check (fiscal_mode in ('off','train','test','live'));
alter table fiscal_coupons drop constraint fiscal_coupons_mode_check, add constraint fiscal_coupons_mode_check check (mode in ('train','test','live'));
