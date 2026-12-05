# Güvenlik notu

portS'un bu sürümünde güvenlik; yerel ağ keşfi, eşleştirme oturumu ve kabul edilmiş dosya aktarımı akışını kapsar.

## Uygulananlar

- Eşleştirme iletişiminde Noise XX protokolü kullanılır.
- Oturum trafiği ChaChaPoly ile şifrelenir.
- Ağ mesajlarında boyut sınırı, bağlantı ve eşleştirme zaman aşımı uygulanır.
- Gelen bağlantılar loopback, private veya link-local ağlarla sınırlandırılır.
- Kabul veya ret kararı şifreli oturum üzerinden gönderilir.
- Güvenlik kodu iki cihazda karşılaştırılabilir.
- İlk eşleştirmede güvenlik kodu karşılaştırması onay kutusuyla zorunlu tutulur.
- Cihaz kimliği zaman tabanlı değil, kalıcı 128-bit rastgele kimlik olarak üretilir.
- Cihaz ve dosya adı alanları doğrulanır; kontrol karakterleri ve path traversal engellenir.
- Dosya teklifleri ve dosya parçaları kabul edilmiş şifreli oturum üzerinden aktarılır.
- Android'de dosyalar kullanıcı tarafından seçilen SAF klasörüne yazılır.
- Var olan dosyaların üzerine yazılmaz; yarım kalan dosyalar temizlenir.
- Dosya boyutu, parça sırası, beklenen toplam boyut ve aktarım mesajları kontrol edilir.
- Bekleyen eşleşme ve dosya teklifleri kaynak tüketimini sınırlamak için sınırlandırılır.
- Android foreground servis yaşam döngüsü uygulama kapanışında durdurulacak şekilde yapılandırılır.

## Mevcut sınırlar

- Güvenilir cihaz listesi ve kalıcı Noise static key pinning henüz uygulanmamıştır.
- Güvenlik kodu kullanıcı tarafından kontrol edilmelidir; uygulama bunu otomatik doğrulamaz.
- mDNS keşfi tek başına cihaz kimliği doğrulamaz.
- Aktarım iptali ve iki cihazdaki ilerleme senkronizasyonu mevcut prototipte hatalı çalışabilir; ayrıntılar için [bug-err.md](./bug-err.md) dosyasına bakın.
- Aktarım devam ettirme ve kalıcı aktarım geçmişi henüz uygulanmamıştır.
- Release paketleri gerçek bir release keystore ile imzalanmalıdır; debug keystore kullanılmaz.
- Okul, şirket veya misafir ağları cihazlar arası bağlantıyı engelleyebilir.

Bu nedenle uygulamayı yalnızca güvendiğiniz yerel ağlarda kullanın ve güvenlik kodu eşleşmeyen bir isteği kabul etmeyin.
