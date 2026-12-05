# Bilinen aktarım sorunları

Bu sürümde dosya aktarımının temel akışı çalışır; ancak büyük dosyalarda aşağıdaki sorunlar görülebilir:

- Aktarım sırasında iptal komutu bazı durumlarda aktarımı hemen durdurmayabilir.
- Gönderici ve alıcıdaki ilerleme çubukları aktarımın ilerleyen aşamalarında farklı yüzdeler gösterebilir.
- Aktarım sürerken eşleşmeyi kaldırma işlemi oturum kilidi nedeniyle gecikebilir; karşı tarafta arayüz durumu hemen güncellenmeyebilir.
- Karşı taraf aktarımı kapatır veya uygulamayı sonlandırırsa diğer cihazın aktarım durumu bir süre güncellenmeyebilir.
- Uygulama kapanışı, arka plan servisi ve açık socket kapanışının zamanlamasına bağlı olarak aktarım birkaç parça daha ilerleyebilir.
- Aktarım devam ettirme ve kalıcı aktarım geçmişi henüz bulunmamaktadır.

Bu sorunlar sonraki aktarım protokolü ve durum senkronizasyonu çalışmasında ele alınacaktır. Yayın öncesi testlerde küçük dosyalarla temel aktarım, büyük dosyayla iptal, bağlantı kopması ve iki taraflı eşleşme kaldırma senaryoları ayrıca kontrol edilmelidir.
