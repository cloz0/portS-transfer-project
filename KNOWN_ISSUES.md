# Beta sürümündeki bilinen sorunlar

Bu dosya `portS 1.0.0-beta.1` için bilinen sınırları ve yayın öncesi kontrol
noktalarını içerir. Bunlar beta sürümünün kapsamını tanımlar; temel eşleşme ve
küçük dosya aktarımı akışının çalışmasına engel değildir.

## Test kapsamı

Android ve Linux gerçek cihazlarda test edilmiştir. Windows ve macOS için
paketleme yapılabilir ancak gerçek cihaz davranışı bu beta sürümünde henüz
doğrulanmamıştır.

## Büyük dosya aktarımı

Bu beta sürümünde büyük dosyalar için aşağıdaki davranışlar henüz kararlı
kabul edilmemelidir:

- İptal komutu bazı durumlarda aktarımı anında durdurmayabilir.
- Gönderici ve alıcıdaki ilerleme yüzdeleri aktarım sırasında kısa süreli
  farklılaşabilir.
- Karşı taraf bağlantıyı kapatır veya uygulamayı sonlandırırsa aktarım durumu
  diğer cihazda gecikmeli güncellenebilir.
- Uygulama kapanışı sırasında birkaç parça daha aktarılabilir.
- Aktarım devam ettirme ve kalıcı aktarım geçmişi bulunmamaktadır.

Büyük dosya aktarımı, sonraki protokol ve durum senkronizasyonu çalışmasının
kapsamındadır. Beta doğrulamasında küçük dosyalarla temel aktarımın yanı sıra
bağlantı kopması ve iptal senaryoları ayrıca gözlemlenmelidir.

## Eşleşme ve bağlantı

- mDNS keşfi ağ tarafından engellenebilir; okul, şirket ve misafir ağlarında
  cihazlar görünmeyebilir.
- Eşleşmeyi kaldırma sırasında devam eden aktarımın arayüz durumu gecikmeli
  güncellenebilir.
- Güvenilir cihaz listesi ve kalıcı Noise static key pinning henüz yoktur.

## Beta çıkış kontrolü

- [ ] İki Android cihazda keşif ve eşleşme
- [ ] İki Linux cihazda keşif ve eşleşme
- [ ] Güvenlik kodunun iki cihazda karşılaştırılması
- [ ] Küçük dosyanın iki yönde aktarılması
- [ ] Android klasör izni ve yeniden açılış davranışı
- [ ] Eşleşmeyi kaldırma ve yeniden eşleşme
- [ ] Release APK'nın gerçek release keystore ile imzalanması
