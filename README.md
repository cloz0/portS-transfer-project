# portS

> Beta: `1.0.0-beta.1` (`beta-v-1.0.0`)

Bu sürüm yalnızca Android ve Linux gerçek cihazlarda test edilmiştir. Windows
ve macOS paketleri henüz gerçek cihazda doğrulanmamıştır. portS hâlâ beta
aşamasındadır; özellikle büyük dosya aktarımında bilinen bug ve hatalar vardır.

portS, aynı yerel ağdaki cihazları bulup güvenli bir eşleştirme bağlantısı kurmak için geliştirilen Flutter ve Rust tabanlı bir uygulamadır.

## Mevcut özellikler

- Aynı yerel ağdaki portS cihazlarını mDNS ile keşfetme
- Android ve Linux üzerinde cihazları listeleme
- Seçilen cihaza eşleştirme isteği gönderme
- Gelen eşleştirme isteğini kabul etme veya reddetme
- Noise XX protokolüyle şifreli eşleştirme oturumu
- İki tarafta karşılaştırılabilen güvenlik kodu
- Eşleşmiş cihaz üzerinden dosya seçip gönderme
- Gelen dosya teklifini kabul etme veya reddetme
- Eşleşmiş cihazlardan gelen dosyaları ilk seçimden sonra yeniden onay istemeden seçilen klasöre kaydetme
- Aktarım ilerlemesi ve iptal kontrolü için beta altyapısı
- Dosyaları şifreli parçalara bölerek aktarma
- Gönderilen ve alınan dosyalar için aktarım ilerleme çubuğu
- Android'de dosya seçici açılırken bağlantıyı koruyan foreground servis
- Koyu temalı, responsive Flutter arayüzü
- Yenileme, bağlantı ve eşleştirme durumları için animasyonlar

Dosya aktarımı, ilk eşleşmede kullanıcı onayı ve sonrasında eşleşmiş cihazlardan otomatik kabul ile şifreli parça aktarımını destekler. Eşleşmiş cihazdan ilk dosya geldiğinde kayıt klasörü bir kez seçilir ve sonraki dosyalar aynı klasöre kaydedilir. Beta sürümünde büyük dosya aktarımı, iptal ve iki cihazdaki ilerleme senkronizasyonu için bilinen sınırlar vardır. Ayrıntılar için [KNOWN_ISSUES.md](./KNOWN_ISSUES.md) dosyasına bakın. Kalıcı aktarım geçmişi henüz eklenmemiştir.

## Güvenlik durumu

Eşleştirme sırasında Noise XX kullanılarak şifreli bir oturum kurulmaya çalışılır. Kullanıcılar, bağlantıyı kabul etmeden önce iki cihazda gösterilen güvenlik kodunu karşılaştırmalıdır.

Bu sürümde kalıcı rastgele cihaz kimliği bulunur ancak güvenilir cihaz listesi ve kalıcı Noise static key doğrulaması bulunmaz. Dosya aktarımı kabul edilmiş şifreli oturum üzerinden yapılır. Uygulama; dosya adı/path traversal, dosya boyutu, parça sırası, private ağ bağlantısı ve Android klasör izinleri için kontroller içerir. Uygulamayı yalnızca güvendiğiniz yerel ağlarda kullanın.

Ayrıntılar için [SECURITY.md](./SECURITY.md) dosyasına bakın.

## Gereksinimler

- Flutter SDK ve Dart SDK (`^3.14.0`)
- Rust `1.100.0` toolchain
- Hedef platform için Flutter derleme araçları

## Nasıl çalışır?

1. Uygulama açılırken cihaz yerel ağda mDNS üzerinden yayınlanır.
2. Uygulama aynı ağdaki diğer portS cihazlarını tarar.
3. Listeden bir cihaz seçilip eşleştirme isteği gönderilir.
4. Karşı cihaz isteği kabul eder veya reddeder.
5. Kabul öncesinde iki cihazdaki güvenlik kodu karşılaştırılır.
6. Kabul edilirse şifreli eşleştirme oturumu tamamlanır.
7. Eşleşme sonrasında dosya gönderme veya gelen dosyayı kaydetme seçilir; aktarım ilerlemesi iki tarafta gösterilmeye çalışılır.

İletişim için sabit TCP portu `39871` kullanılır. Okul, şirket veya misafir ağları cihazlar arası bağlantıyı ya da mDNS trafiğini engelleyebilir.

## Geliştirme ortamında çalıştırma

```bash
flutter pub get
flutter run
```

Bağlı cihazları görmek için:

```bash
flutter devices
```

Linux masaüstünde çalıştırmak için:

```bash
flutter run -d linux
```

## APK oluşturma

Telefona yüklenebilir release APK oluşturmak için:

```bash
flutter build apk --release
```

APK şu klasöre oluşturulur:

```text
build/app/outputs/apk/release/app-release.apk
```

Geliştirme/debug APK’sı için:

```bash
flutter build apk --debug
```

Debug APK’nın konumu:

```text
build/app/outputs/apk/debug/app-debug.apk
```

## Linux uygulaması oluşturma

```bash
flutter build linux --debug
```

Linux uygulaması şu klasöre oluşturulur:

```text
build/linux/x64/debug/bundle/ports
```

Uygulamayı çalıştırmak için:

```bash
build/linux/x64/debug/bundle/ports
```

Linux derlemesi için `cmake` ve `ninja` araçlarının kurulu olması gerekir.

## Teknoloji

- Flutter / Dart: arayüz
- Rust: yerel ağ keşfi ve güvenli eşleştirme protokolü
- `flutter_rust_bridge`: Flutter ile Rust arasındaki köprü
