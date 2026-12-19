# PDF Not 5.0

PDF açıp üstüne kalemle yazma uygulaması.

## APK nasıl alınır (GitHub ile)

1. Zip'i bilgisayarda bir klasöre çıkar.
2. github.com'da hesap aç / giriş yap.
3. Sağ üstteki **+** > **New repository**. İsim ver (ör. `pdf-not`), **Create repository**.
4. Açılan sayfada **"uploading an existing file"** linkine tıkla.
5. Çıkardığın klasörün **içindekileri** (`.github`, `lib`, `pubspec.yaml`, `BENI_OKU.md`) sürükleyip bırak.
   `.github` klasörünün de gittiğinden emin ol, APK'yı o üretiyor.
6. Aşağıdan **Commit changes**.
7. Üstteki **Actions** sekmesine geç. "APK Olustur" çalışmaya başlar (5-10 dk).
   Yeşil tik olunca üstüne tıkla, en altta **Artifacts** kısmından **PDF-Not-APK**'yı indir.
8. İnen zip'in içindeki `app-release.apk`'yı telefona at ve kur
   (telefon "bilinmeyen kaynak" izni isterse ver).

Kırmızı çarpı çıkarsa: hatalı adıma tıkla, hata yazısını kopyalayıp bana gönder.

## Kullanım

- **El**: kaydır, iki parmakla yakınlaştır.
- **Kalem / Fosforlu**: tek parmakla yaz. Yazarken iki parmakla kaydırıp yakınlaştırabilirsin.
  Seçili kaleme tekrar dokununca renk ve kalınlık seçilir.
- **Silgi**: iki modu var, simgedeki rakam hangisinde olduğunu gösterir. Silgiye tekrar dokununca ayarlar açılır.
  **1 = parça parça** (üstünden geçtiğin kısım silinir), **2 = tek dokunuşta sil** (yazıya bir kez dokun, çizgi komple gider).
- **Geri al / İleri al**: alt barda.
- Sağ üstteki sayı: sayfaya git. Çöp ikonu: o sayfadaki tüm yazıları siler.
- Notlar otomatik kaydedilir. Kapatıp açınca da silinebilir/düzenlenebilir.

## 5.0'da yeni (tasarım yenilendi)

- **Yeni tasarım dili**: yeni renk paleti (açık ve koyu), yuvarlak köşeler, yumuşak gölgeler, sade tipografi, kenardan kenara (edge-to-edge) ekran.
- **Kitaplık**: büyük başlık, yuvarlak arama kutusu, "Devam et" şeridi, klasör kartları ve PDF'lerin kapak resimli ızgarası. Her kartta okuma ilerleme çubuğu ve "Sayfa 12 / 40". Kapak resimleri bir kez üretilip saklanır. Karta uzun basınca ya da ⋯ düğmesine dokununca taşı/sil paneli açılır.
- **Okuyucu üst çubuğu**: bulanık cam efektli, başlık ortada, sayfa sayısı hap şeklinde rozet.
- **Okuyucu alt çubuğu**: kenardan kenara düz çubuk yerine ortada yüzen, yuvarlak, gölgeli araç çubuğu; seçili araç mavi yuvarlak vurgulu.
- **Sayfa göstergesi**: kaydırırken sağda "12 / 40" baloncuğu çıkar. Baloncuğu dikey sürükleyerek hızlıca sayfa atlarsın.
- **Sayfalar**: aralarındaki boşluk büyüdü, gölgeleri daha yumuşak. Açılış ve kapanışta yumuşak geçiş animasyonu.
- Ikonlar yuvarlak uçlu sete geçti; yüzen araç kutusu ve paneller aynı stile uydu.

## 4.9'da yeni

- **Yeni menü**: üç nokta artık açılır liste değil; koyu, yuvarlak köşeli, ikon + etiketli karolardan oluşan sade bir panel (Gezin / Sayfa / Görünüm / Ayarlar). Açık olan ayarlar mavi vurgulu görünür.
- **Sayfa boyutu**: menünün en üstünde. − / + düğmeleri, kaydırıcı (%25'e kadar küçültme), "Genişliğe sığdır", "Tüm sayfa" ve "%50" kısayolları.
- **Daha akıcı kaydırma**: kaydırırken ve yakınlaştırırken sayfalar hızlı, düşük çözünürlükte çizilir; hareket durunca (yarım saniyeden kısa) keskin sürüm gelir. Yakındaki sayfalar önceden hazırlanır, ekrandan uzak sayfalar bellekten atılır, büyük resimler gereğinden büyük çözülmez.

- **Düz çizgi / daire**: kalemi basılı tutunca dönüşüm artık kalemin küçük titremesinden etkilenmiyor. Düz çizgiye dönünce kalemi oynatarak çizginin ucunu istediğin yere getirebilirsin.
- **Akıllı fosforlu**: yazı dizini boş çıktıysa artık kalıcı kaydedilmiyor (eskiden hata bir kez olunca hep bozuk kalabiliyordu), bir sonraki açılışta yeniden çıkarılır. Kelimeye oturmadığında nedenini bir kez ekranda yazar (yazı hazırlanıyor / taranmış PDF / sayfa okunamadı).

## 4.8'de yeni

- **Önizleme ekranı**: üç nokta menüsü > "Önizleme (tüm sayfalar)". Tüm sayfalar büyük, yuvarlak köşeli kartlarda görünür; açık olan sayfa mavi çerçeveli ve açılışta ona kaydırılır; sayfa numarası köşede rozet olarak durur; yer imi ve not simgeleri kartın üstünde görünür. Karta dokununca o sayfaya gider.

## 4.6 ve 4.7'de yeni

- **Başka uygulamadan PDF paylaşınca PDF Not da çıkar** (Paylaş menüsü ve "Birlikte aç"). Seçince PDF kitaplığa eklenir ve açılır. Aynı ad ve boyutta zaten varsa yenisini oluşturmaz, eskisini açar (notların durur).
- Yüzen kutu: kaydır, kalem, silgi, alıntı ve ✨ (Gemini / Claude / ChatGPT açılır bölmesi).

## 4.5'te yeni

- **Çift dokunuş menüyü açar / kapatır.** Çift dokunuşla yakınlaştırma kapatıldı (yakınlaştırma için iki parmakla sıkıştır ya da + / − düğmeleri). Üç dokunuş yine kalem ↔ silgi.
- **Yüzen kutu küçüldü**: sadece kalem, silgi ve ekran alıntısı var. Altındaki ✨ düğmesi Gemini / Claude / ChatGPT kısayollarını açılır bölmede gösterir (varsayılan kapalı). Kaydır, fosforlu, geri/ileri al alt çubukta durur.
- **Soru işaretleri (doğru / yanlış / boş / yıldız) silgiyle silinir ve geri al tuşuyla geri alınır.**
- **İşaret modu**: işaret aracını seçince alt çubukta dört tür düğmesi açılır, kutu açmadan tür değiştirirsin; seçim kalıcıdır.
- **Pil**: yazarken sadece notu değişen sayfa yeniden çizilir; notlar her çizgiden sonra değil 3 sn sonra (ve uygulama arka plana giderken hemen) kaydedilir.

## 4.4'te yeni

- **Pil**: sayfa yüklenirken sürekli dönen göstergeler yüzünden uygulama boşta bile sürekli kare çiziyordu, durduruldu. Ayrıca her sayfa kendi katmanında çizilir, yazarken tüm sayfalar yeniden çizilmez. Ekran uyanık kalma ve sayfa kalitesi aynı.
- **Küçültme**: sayfa artık gerçekten %25'e kadar küçülür (önceki sürümde sistem izin vermiyordu).
- Tek dokunuşla menü açma kaldırıldı (not alırken bozuyordu). Menü yine üstteki ok tutamacıyla açılır.
- Yapay zekâ butonları: hata olursa ekranda sebebi yazar. Serbest pencere (Samsung pop-up / freeform) açıksa küçük pencerede, ekran bölünmüşse yan pencerede açılır.

## 4.3'te yeni

- **Karanlık mod**: Kitaplıktaki ve okuyucudaki üç nokta menüsünde "Karanlık mod" (Sistem → Açık → Koyu). Koyu seçilince hem uygulama hem PDF sayfaları kararır.
- **Sayfa %25'e kadar küçülür** (iki parmakla sıkıştır ya da Ctrl + tekerlek). Çift dokunuş küçükken %100'e döndürür.
- Kitaplıkta başlığın yanında sürüm yazar (v4.3): yeni derlemeyi kurduğunu buradan anlarsın.

## 4.2'de yeni

- **Menüler artık sayfaya dokununca kapanmaz.** Sadece bir süre (varsayılan 10 sn) hiç dokunmazsan kapanır.
  Süre: üç nokta menüsü > "Menü kapanma süresi" (5 / 10 / 20 / 40 sn).
- **Yapay zekâ kısayolları** (Gemini · Claude · ChatGPT): ekran alıntısı alınca altta bir şerit çıkar,
  birine bas, uygulama açılır, alıntıyı yapıştır. Şerit 12 sn sonra kaybolur; her zaman da alt çubuktaki,
  yüzen araçlardaki ya da üç nokta menüsündeki yıldız (✨) simgesiyle ulaşılır.
  Android'de uygulama kuruluysa o açılır, değilse site açılır; ekranı böldüysen (çoklu pencere) yan pencerede açılır.
  Windows'ta Chrome/Edge'in küçük uygulama penceresinde açılır, istediğin gibi büyütürsün.
- **Silgi: 2 mod** (yukarıda "Silgi" maddesine bak). Silgiyle tek dokunuş artık silme yapar.

## 4.1'de yeni

- **Ekran alıntısı** (Windows'taki Ekran Alıntısı Aracı gibi): alt çubukta, üç nokta menüsünde ya da yüzen
  araçlarda **kırpma** ikonu (PC'de Ctrl+Shift+S). Ekran kararır, istediğin alanı sürükle; parmağı/fareyi
  bırakınca o kısım **panoya resim olarak kopyalanır**. Sonra yapay zekâ sohbetine yapıştır (Ctrl+V / uzun bas > yapıştır).
  Esc ya da X ile vazgeçilir. Daha net görüntü için önce yakınlaştırıp sonra alıntı al.
- **Menüler kendiliğinden kapanır**: üst ve alt çubuk 4 sn sonra ya da sayfaya dokununca saklanır.
  Geri getirmek için üstteki küçük ok tutamacına dokun (PC'de fareyi ekranın üst/alt kenarına götür).
  Üç nokta menüsü > "Menüleri otomatik gizle" ile kapatıp açabilirsin.
- **Yüzen araçlar**: kaydır, kalem, fosforlu, silgi, geri/ileri al ve ekran alıntısı olan küçük bir pano.
  Üstündeki tutamaçtan sürükleyip istediğin yere koy; tutamağa dokununca küçülür/açılır.
  Menüden "Yüzen araçları gizle/göster".

Not: Android'de resmin panoya girmesi için GitHub derlemesi küçük bir yardımcı kod ekler
(`Panoya resim kopyalama` adımı). Bazı uygulamalar panodan resim yapıştırmayı desteklemeyebilir;
Windows'ta Chrome, Word, Paint ve yapay zekâ siteleri sorunsuz yapıştırır.

## 4.0'da yeni

- **Sayfa döndürünce yazılar, işaretler ve yazı kutuları da döner.**
- **Arama**: üstteki büyüteç (PC'de Ctrl+F). Sonuçlar sarıyla boyanır, ok tuşlarıyla gezilir.
- **Metin seç / kopyala**: alt çubukta "satırlar" ikonu. Yazının üstünden sürükle, *Kopyala* ya da *Vurgula*.
- **Akıllı fosforlu**: fosforlu kalemle yazının üstünden geçince kelimelere düzgünce oturur
  (fosforlu kaleme tekrar dokununca açıp kapatılır; yazısı olmayan yerde normal çizer).
- **Yazı kutusu**: alt çubukta "T" ikonu. Dokun, yaz. Yazıya dokununca düzenle / taşı / sil.
- **Notlu PDF**: üç nokta menüsü > "Notlu PDF olarak dışa aktar". Notlu sayfalar görüntü olarak işlenir.
- **Klasörler**: ana ekranda klasör oluştur, PDF'in yanındaki menüden "Klasöre taşı".
- **Telefon ↔ PC aktarım**: ana ekran menüsü. Aynı Wi-Fi'de bir cihazda "Sunucuyu aç", adresi PC tarayıcısına yaz
  ya da diğer cihazdaki PDF Not'tan bağlan. PDF'ler ve notlar iki yöne gider.
- **Otomatik yedek**: notlar, ayarlar ve klasörler günde bir kez yedeklenir (son 7 gün). Menü > Yedekler.

Notlar: arama/kopyalama sadece içinde gerçek yazı olan PDF'lerde çalışır (taranmış PDF'lerde yazı yoktur).
İlk açılışta büyük PDF'lerin yazısı arka planda hazırlanır.
