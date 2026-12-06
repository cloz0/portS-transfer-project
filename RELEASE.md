# Release akışı

## Bir kere yapılacak GitHub ayarları

Android release keystore GitHub'a yüklenmez. Keystore base64'e çevrilip şu
Actions secret'ları oluşturulur:

- `ANDROID_KEYSTORE_BASE64`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`
- `ANDROID_STORE_PASSWORD`

Linux/macOS için:

```bash
base64 -w 0 android/ports-release-key.jks
```

Çıktı `ANDROID_KEYSTORE_BASE64` secret'ına girilir. macOS'ta `-w 0` yerine
`base64 -i android/ports-release-key.jks | tr -d '\n'` kullanılabilir.

## Yeni beta release

Önce tag yerel olarak oluşturulur ve GitHub'a gönderilir:

```bash
git tag -a beta-v-1.0.0 -m "portS beta v1.0.0"
git push origin main --follow-tags
```

Tag gönderilince `.github/workflows/release.yml` Android APK, Linux AppImage,
Windows ZIP ve macOS ZIP üretir. Workflow sonunda GitHub'da taslak bir Release
oluşur. Dosyalar kontrol edildikten sonra Release sayfasından `Publish release`
seçilir.

macOS paketi bu aşamada imzasızdır; dağıtım öncesi Apple Developer signing ve
notarization ayrıca yapılandırılmalıdır.
