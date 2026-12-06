# Güvenlik

Bu belge `portS 1.0.0-beta.1` sürümündeki güvenlik kapsamını ve bilinen
sınırlamaları açıklar.

## Uygulanan kontroller

- Eşleşme iletişiminde Noise XX kullanılır.
- Oturum trafiği ChaChaPoly ile şifrelenir.
- Güvenlik kodu iki cihazda gösterilir ve kullanıcıdan karşılaştırması istenir.
- Ağ mesajları boyut, bağlantı ve zaman aşımı sınırlarına tabidir.
- Gelen bağlantılar loopback, private veya link-local ağlarla sınırlandırılır.
- Cihaz kimliği 128-bit rastgele değer olarak kalıcı saklanır.
- Cihaz, dosya adı, dosya boyutu ve dosya yolu alanları doğrulanır.
- Path traversal, kontrol karakterleri ve beklenmeyen parça sırası reddedilir.
- Dosya aktarımı yalnızca kabul edilmiş şifreli oturum üzerinden yapılır.
- Android'de dosyalar kullanıcının seçtiği SAF klasörüne yazılır.
- Var olan dosyaların üzerine yazılmaz; yarım kalan dosyalar temizlenir.
- Bekleyen eşleşme ve dosya teklifleri kaynak tüketimini sınırlayacak şekilde
  sınırlandırılır.

## Sınırlamalar

- Güvenlik kodu otomatik doğrulanmaz; kullanıcı iki cihazdaki kodu kendisi
  karşılaştırmalıdır.
- mDNS keşfi cihaz kimliği doğrulaması değildir.
- Güvenilir cihaz listesi ve kalıcı Noise static key pinning beta sürümünde
  bulunmaz.
- Büyük dosya aktarımında iptal ve ilerleme senkronizasyonu için bilinen
  sorunlar vardır; ayrıntılar [KNOWN_ISSUES.md](./KNOWN_ISSUES.md) dosyasındadır.
- Aktarım devam ettirme ve kalıcı aktarım geçmişi yoktur.
- Release paketleri gerçek release anahtarıyla imzalanmalıdır; debug keystore
  kullanılmamalıdır.

Uygulamayı yalnızca güvendiğiniz yerel ağlarda kullanın. Güvenlik kodu
eşleşmeyen bir isteği kabul etmeyin.

## Güvenlik bildirimi

Güvenlik açığı bildirmek için GitHub deposunda özel bir issue veya iletişim
kanalı kullanılmalıdır. Açık, çalışır istismar ayrıntılarını herkese açık issue
olarak paylaşmadan önce proje sahibine bildirin.
