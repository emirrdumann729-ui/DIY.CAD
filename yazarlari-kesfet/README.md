# Yazarları Keşfet (HTML sürümü)

`yazarlari-kesfet.html` tek başına çalışır: çift tıklayıp tarayıcıda açın. İnternet, kurulum ve hesap gerekmez.

## Kayıt
Ad, notlar, her cevap, ipuçları, yarım kalan test, bilgi kartları, çalışma günleri ve başarımlar yapıldığı anda
tarayıcının `localStorage` alanına yazılır (`yazarlari_kesfet_v1`). Tarayıcı verileri silinirse kayıt da silinir;
**Kayıt** sayfasından yedek dosyası alınıp başka cihaza yüklenebilir.

## Android sürümünden kalan kurallar
- 10 soru, 4 seçenek; bir testte aynı soru metni iki kez çıkmaz.
- Havuz bitmeden soru tekrarlanmaz: seçilen grup, aynı dönemin öbür grubu, yanlışlar, en eski çözülenler.
- En çok 3 ipucu; ardından bir yanlış seçenek elenir. Can sistemi yoktur.
- Yazar 2 farklı doğruyla, eser 1 doğruyla öğrenilmiş sayılır.

## Değiştirme
İçerik `kaynak/icerik*.txt` ve `kaynak/turler.txt` dosyalarındadır:
`#P` dönem, `#G` grup, `@` sanatçı, `-` bilgi, `* eser|tür|özet|kişiler`. Sorular bu satırlardan üretilir.
Yeni bilgi ve eserleri ilgili sanatçının **sonuna** ekleyin; soru kimlikleri sıraya bağlıdır, araya eklemek eski kayıtları kaydırır.
Türün başındaki `~`, o eser için "hangi türde" sorusu üretilmesini engeller.

    python3 kaynak/derle.py     # yazarlari-kesfet.html dosyasını yeniden üretir
    cd kaynak && node sina.js   # soru havuzunu denetler
