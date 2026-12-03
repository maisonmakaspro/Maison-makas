-- QR / web randevusu da bildirim üretir: tetikleyici, sistem hazırlığı ve yetkiler.
-- Yerelde pg_net yoktur; test için net.http_post'u taklit eden bir uzantı kurulu olmalıdır
-- (çağrıları net._cagrilar tablosuna yazar). Gerçek projede pg_net kendisi çağrıyı gönderir.
\set ON_ERROR_STOP 1
\pset footer off
set client_min_messages = notice;

\set sahip '''11111111-1111-1111-1111-111111111111'''
\set ustaK '''22222222-2222-2222-2222-222222222222'''
\set salon '''aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'''
\set u1    '''b1111111-1111-1111-1111-111111111111'''
\set u2    '''b2222222-2222-2222-2222-222222222222'''
\set h1    '''c1111111-1111-1111-1111-111111111111'''

reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  (:sahip, 'sahip@t', '{"ad_soyad":"Ahmet Şahin"}'), (:ustaK, 'usta@t', '{"ad_soyad":"Mehmet Usta"}');

insert into public.salonlar (id, sahip_id, kisa_ad, ad, yayinda) values (:salon, :sahip, 'maison-ahmet', 'Maison Ahmet', true);
insert into public.ustalar (id, salon_id, kullanici_id, ad, sira) values (:u1, :salon, :sahip, 'Ahmet', 1);
insert into public.ustalar (id, salon_id, kullanici_id, ad, sira) values (:u2, :salon, :ustaK, 'Mehmet', 2);
insert into public.hizmetler (id, salon_id, ad, sure_dk, fiyat, kategori, sira, hedef) values (:h1, :salon, 'Saç kesimi', 30, 400, 'sac', 1, 'bay');
insert into public.calisma_saatleri (salon_id, usta_id, gun, baslangic, bitis)
select :salon::uuid, u::uuid, g, '09:00', '19:00' from generate_series(1, 7) g, (values (:u1), (:u2)) t(u);
select set_config('request.jwt.claim.sub', :sahip, false); set role authenticated;
select public.bildirim_jetonu_kaydet('jeton-sahip-pro-000000000001', 'pro', 'android', 'tr');
reset role; select set_config('request.jwt.claim.sub', :ustaK, false); set role authenticated;
select public.bildirim_jetonu_kaydet('jeton-usta-pro-0000000000001', 'pro', 'android', 'en');
-- Aynı sahibin Maison Makas (müşteri) uygulamasındaki jetonu: salon bildirimi oraya GİTMEMELİ.
reset role; select set_config('request.jwt.claim.sub', :sahip, false); set role authenticated;
select public.bildirim_jetonu_kaydet('jeton-sahip-musteri-00000001', 'musteri', 'android', 'tr');
reset role; select set_config('request.jwt.claim.sub', '', false);

-- 1. Ziyaretçi QR sayfasından randevu alır → tetikleyici bildirim fonksiyonunu çağırır.
set role anon;
select public.qr_sepet_randevu_al(:salon, 'Ali Kaya', '05321112233',
  jsonb_build_array(jsonb_build_object('kisi', 'Ali Kaya',
    'baslangic', ((((now() at time zone 'Europe/Istanbul')::date + 2) + time '10:00') at time zone 'Europe/Istanbul'),
    'usta', :u2, 'hizmetler', jsonb_build_array(:h1))), 'deneme') as qr_tamam;
reset role;

do $$
declare
  v_id uuid;
  c record;
begin
  select id into v_id from public.randevular where misafir_ad = 'Ali Kaya';
  if v_id is null then raise exception 'TEST HATASI: QR randevusu yazılmadı'; end if;
  if (select count(*) from net._cagrilar) <> 1 then
    raise exception 'TEST HATASI: QR randevusu için bildirim çağrısı sayısı % (1 olmalı)', (select count(*) from net._cagrilar);
  end if;
  select * into c from net._cagrilar;
  if c.url <> 'https://fhxwtfefinoaetlpxbpr.supabase.co/functions/v1/smart-function' then
    raise exception 'TEST HATASI: yanlış adres %', c.url;
  end if;
  if c.body ->> 'randevu' <> v_id::text or c.body ->> 'kaynak' <> 'tetik' then
    raise exception 'TEST HATASI: yanlış gövde %', c.body;
  end if;
  raise notice 'GEÇTİ: QR randevusu yazılınca veritabanı bildirim fonksiyonunu çağırır';
end $$;

-- 2. Mağaza (dukkan) randevusu, blok ve iptal edilmiş kayıt bildirim çağrısı üretmez.
select set_config('request.jwt.claim.sub', :sahip, false); set role authenticated;
select public.blok_ekle(:u1, now() + interval '5 days', now() + interval '5 days 1 hour');
select public.dukkan_randevusu(:salon, :u1, now() + interval '6 days', array[:h1]::uuid[], 'Veli', '05320000000');
reset role;
do $$ begin
  if (select count(*) from net._cagrilar) <> 1 then
    raise exception 'TEST HATASI: dükkan randevusu ya da blok için çağrı yapıldı (% çağrı)', (select count(*) from net._cagrilar);
  end if;
  raise notice 'GEÇTİ: dükkan randevusu ve blok bildirim çağrısı üretmez';
end $$;

-- 3. Bildirim fonksiyonu servis anahtarıyla hazırlığı ister: müşteri hesabı olmayan randevu da gelir.
select set_config('request.jwt.claim.sub', '', false); set role service_role;
create temp table sonuc as
  select public.randevu_bildirimi_sistem((select id from public.randevular where misafir_ad = 'Ali Kaya')) as j;
grant select on sonuc to public;
reset role;
do $$
declare j jsonb := (select j from sonuc);
begin
  if j is null then raise exception 'TEST HATASI: hazırlık boş döndü'; end if;
  if j ->> 'olay' <> 'yeni' then raise exception 'TEST HATASI: olay %', j ->> 'olay'; end if;
  if j ->> 'musteri' <> 'Ali Kaya' then raise exception 'TEST HATASI: müşteri adı %', j ->> 'musteri'; end if;
  if j ->> 'salon' <> 'Maison Ahmet' then raise exception 'TEST HATASI: salon %', j ->> 'salon'; end if;
  if j ->> 'usta' <> 'Mehmet' then raise exception 'TEST HATASI: usta %', j ->> 'usta'; end if;
  if j ->> 'hizmetler' <> 'Saç kesimi' then raise exception 'TEST HATASI: hizmet %', j ->> 'hizmetler'; end if;
  if j ->> 'baslangic' !~ '^\d{4}-\d{2}-\d{2} 10:00$' then raise exception 'TEST HATASI: saat %', j ->> 'baslangic'; end if;
  if jsonb_array_length(j -> 'alicilar') <> 2 then raise exception 'TEST HATASI: alıcı sayısı % (2 olmalı)', jsonb_array_length(j -> 'alicilar'); end if;
  if not (j -> 'alicilar') @> '[{"jeton": "jeton-sahip-pro-000000000001", "dil": "tr"}, {"jeton": "jeton-usta-pro-0000000000001", "dil": "en"}]'::jsonb then
    raise exception 'TEST HATASI: alıcılar salon sahibi ve usta olmalı: %', j -> 'alicilar';
  end if;
  if (j -> 'alicilar')::text like '%musteri-0000%' then raise exception 'TEST HATASI: müşteri uygulamasının jetonuna gitti'; end if;
  raise notice 'GEÇTİ: bildirim salon sahibinin ve ustanın Makas Pro telefonlarına hazırlanır (müşteri uygulaması dışarıda)';
end $$;

-- 4. İkinci kez hazırlanmaz (aynı olay bir kez); uygulamanın eski yolu da ikinci bildirim çıkarmaz.
select set_config('request.jwt.claim.sub', '', false); set role service_role;
do $$ begin
  if public.randevu_bildirimi_sistem((select id from public.randevular where misafir_ad = 'Ali Kaya')) is not null then
    raise exception 'TEST HATASI: aynı olay ikinci kez hazırlandı';
  end if;
  raise notice 'GEÇTİ: aynı randevu için ikinci bildirim hazırlanmaz';
end $$;
reset role;

-- 5. Eski randevu için sistem fonksiyonu bir şey yapmaz (30 dakikadan eski).
insert into public.randevular (id, salon_id, usta_id, misafir_ad, aralik, kaynak, durum, olusturuldu)
values ('d1111111-1111-1111-1111-111111111111', :salon, :u1, 'Eski', tstzrange(now() + interval '8 days', now() + interval '8 days 30 minutes'),
        'web', 'onaylandi', now() - interval '2 hours');
set role service_role;
do $$ begin
  if public.randevu_bildirimi_sistem('d1111111-1111-1111-1111-111111111111') is not null then
    raise exception 'TEST HATASI: eski randevu için bildirim hazırlandı';
  end if;
  if public.randevu_bildirimi_sistem(gen_random_uuid()) is not null then
    raise exception 'TEST HATASI: olmayan randevu için bildirim hazırlandı';
  end if;
  raise notice 'GEÇTİ: eski ya da olmayan randevu için bildirim çıkmaz';
end $$;
reset role;

-- 6. Yetkiler: yalnız service_role çağırabilir; jetonlar ziyaretçiye ya da girişli kullanıcıya sızmaz.
do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    execute format('set role %I', r);
    begin
      perform public.randevu_bildirimi_sistem((select id from public.randevular limit 1));
      raise exception 'TEST HATASI: % sistem hazırlığını çağırabildi', r;
    exception when insufficient_privilege then null;
    end;
    reset role;
  end loop;
  raise notice 'GEÇTİ: anon ve girişli kullanıcı randevu_bildirimi_sistem çağıramaz (jetonlar korunur)';
end $$;
do $$ begin
  set role anon;
  begin
    perform public.randevu_yeni_bildir();
    raise exception 'TEST HATASI: anon tetikleyici fonksiyonunu çağırabildi';
  exception when insufficient_privilege then null;
  end;
  reset role;
  raise notice 'GEÇTİ: tetikleyici fonksiyonu doğrudan çağrılamaz';
end $$;

-- 7. Bildirim sıraya alınamasa bile randevu yazılır (pg_net bozuk / kapalı olsa da müşteri randevusu kaybolmaz).
alter function net.http_post(text, jsonb, jsonb, jsonb, integer) rename to http_post_yedek;
set role anon;
select public.qr_sepet_randevu_al(:salon, 'Zeynep Demir', '05324445566',
  jsonb_build_array(jsonb_build_object('kisi', 'Zeynep Demir',
    'baslangic', ((((now() at time zone 'Europe/Istanbul')::date + 3) + time '11:00') at time zone 'Europe/Istanbul'),
    'usta', :u1, 'hizmetler', jsonb_build_array(:h1)))) as qr_tamam;
reset role;
alter function net.http_post_yedek(text, jsonb, jsonb, jsonb, integer) rename to http_post;
do $$ begin
  if not exists (select 1 from public.randevular where misafir_ad = 'Zeynep Demir') then
    raise exception 'TEST HATASI: bildirim çağrısı bozulunca randevu yazılmadı';
  end if;
  raise notice 'GEÇTİ: bildirim çağrısı çalışmasa bile randevu yazılır';
end $$;

do $$ begin raise notice 'TÜM TESTLER BİTTİ'; end $$;
