-- ============================================================================
-- Maison Makas · QR / web randevusu da bildirim göndersin
--
-- Supabase → SQL Editor → New query → tamamını yapıştır → Run.
-- 20261024120000_push_bildirim.sql'den sonra çalıştırılır. İki kez çalışırsa zararı yoktur.
--
-- Sorun: Bildirim fonksiyonunu yalnız uygulamalar çağırıyordu. Müşteri QR'dan (web sayfası) randevu
-- alınca hiçbir uygulama çalışmadığı için salon sahibinin telefonuna bildirim gitmiyordu.
-- Çözüm: randevular tablosuna yeni bir web/uygulama randevusu yazılınca veritabanı, bildirim
-- fonksiyonunu (smart-function) kendisi çağırır. Her olay için bildirim yine yalnız bir kez gider
-- (gonderilen_bildirimler), yani uygulama da çağırsa ikinci bildirim çıkmaz.
-- ============================================================================

begin;

-- Veritabanından HTTP çağrısı yapmak için (pg_net; Supabase'te hazır gelir, kapalıysa burada açılır).
create extension if not exists pg_net;

-- Sistemin kullanacağı hazırlık fonksiyonu: randevu_bildirimi_hazirla'nın giriş yapmış kullanıcı
-- gerektirmeyen hâli. Yalnız "yeni randevu" olayını hazırlar; müşteri hesabı olmayan (QR) randevuyu da kapsar.
-- Yalnız service_role çalıştırabilir; bildirim fonksiyonu bunu servis anahtarıyla çağırır.
create or replace function public.randevu_bildirimi_sistem(p_randevu uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  r public.randevular%rowtype;
  v_salon public.salonlar%rowtype;
  v_alicilar uuid[];
  v_sonuc jsonb;
begin
  select * into r from public.randevular where id = p_randevu;
  if not found then
    return null;
  end if;
  if r.tur <> 'randevu' or r.kaynak not in ('web', 'uygulama')
     or r.durum not in ('bekliyor', 'onaylandi')
     or r.olusturuldu <= now() - interval '30 minutes' then
    return null;
  end if;

  insert into public.gonderilen_bildirimler (randevu_id, olay) values (r.id, 'yeni')
  on conflict do nothing;
  if not found then
    return null;
  end if;

  select * into v_salon from public.salonlar where id = r.salon_id;
  select array_agg(distinct k) into v_alicilar
  from (
    select v_salon.sahip_id as k
    union all
    select u.kullanici_id from public.ustalar u where u.id = r.usta_id and u.aktif and u.kullanici_id is not null
  ) a;

  select jsonb_build_object(
    'olay', 'yeni',
    'randevu', r.id,
    'salon', v_salon.ad,
    'baslangic', to_char(lower(r.aralik) at time zone v_salon.saat_dilimi, 'YYYY-MM-DD HH24:MI'),
    'musteri', coalesce(nullif(trim(p.ad_soyad), ''), r.misafir_ad, ''),
    'usta', coalesce(u.ad, ''),
    'hizmetler', coalesce((select string_agg(h.ad, ', ' order by h.ad) from public.randevu_hizmetleri h
                           where h.randevu_id = r.id), ''),
    'alicilar', coalesce((select jsonb_agg(jsonb_build_object('jeton', j.jeton, 'dil', j.dil))
                          from public.bildirim_jetonlari j
                          where j.kullanici_id = any (v_alicilar) and j.uygulama = 'pro'), '[]'::jsonb)
  ) into v_sonuc
  from (select 1) bir
  left join public.profiller p on p.id = r.musteri_id
  left join public.ustalar u on u.id = r.usta_id;
  return v_sonuc;
end;
$$;

revoke execute on function public.randevu_bildirimi_sistem(uuid) from public, anon, authenticated;
grant execute on function public.randevu_bildirimi_sistem(uuid) to service_role;

-- Yeni randevu yazılınca bildirim fonksiyonunu çağırır (istek işlem bitince, arka planda gider).
-- Çağrı başarısız olsa bile randevu yazılır: hata yutulur.
create or replace function public.randevu_yeni_bildir()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    perform net.http_post(
      url := 'https://fhxwtfefinoaetlpxbpr.supabase.co/functions/v1/smart-function',
      headers := '{"Content-Type": "application/json"}'::jsonb,
      body := jsonb_build_object('randevu', new.id, 'kaynak', 'tetik')
    );
  exception when others then
    raise warning 'Randevu bildirimi sıraya alınamadı: %', sqlerrm;
  end;
  return null;
end;
$$;
revoke execute on function public.randevu_yeni_bildir() from public, anon, authenticated;

drop trigger if exists randevu_yeni_bildir on public.randevular;
create trigger randevu_yeni_bildir
  after insert on public.randevular
  for each row
  when (new.tur = 'randevu' and new.kaynak in ('web', 'uygulama') and new.durum in ('bekliyor', 'onaylandi'))
  execute function public.randevu_yeni_bildir();

commit;
