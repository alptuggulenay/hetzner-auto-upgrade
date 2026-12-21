# Hetzner Otomatik Yükseltme

[English](README.md) · **Türkçe**

Hetzner Cloud sunucunuzu büyütmek istiyorsunuz ama istediğiniz paket bulunduğunuz lokasyonda stokta yok mu? Bu GitHub Actions iş akışı her 5 dakikada bir kontrol eder. Paket stoğa girdiği anda sunucunuzu yükseltir ve size Telegram'dan haber verir.

Açık kalması gereken bir bilgisayara ya da kod bilgisine ihtiyacınız yok. Her şeyi GitHub çalıştırır, kurulumu da tarayıcıdan yaparsınız.

## Nasıl çalışır

Her 5 dakikada bir iş akışı şunları yapar:

1. Sunucunuzu adından bulur, mevcut paketini ve lokasyonunu okur.
2. Hedef paketin o lokasyonda stokta olup olmadığını Hetzner API'sine sorar.
3. Stokta yoksa hiçbir şey yapmaz, bir sonraki çalışmada tekrar bakar.
4. Stoktaysa:
   1. Sunucuyu düzgünce kapatır. 3 dakika içinde kapanmazsa zorla kapatır.
   2. Paketi değiştirir.
   3. Sunucuyu yeniden açar.
   4. Yeni paketin gerçekten uygulandığını kontrol eder.
5. Size Telegram'dan haber verir ve yanlışlıkla bir daha çalışmasın diye **kendini kapatır**.

Bir şey ters giderse sunucuyu yeniden açmayı dener, hatayı size gönderir ve kendini kapatır.

> Yükseltme sırasında sunucunuz **birkaç dakika kapalı kalır** (genelde 1-3 dakika). Yükseltme günün herhangi bir saatinde başlayabilir.

## Kurulum

### 1. Kendi kopyanızı oluşturun

Bu sayfanın üstündeki **Use this template → Create a new repository** düğmesine tıklayın.

- Kopyanızı **Public** yapın. Public repolarda GitHub Actions dakikaları ücretsiz ve sınırsızdır. Her 5 dakikada bir çalışan private bir repo ayda yaklaşık 8.600 dakika harcar. Bu, ücretsiz 2.000 dakikanın çok üstündedir. Anahtarlarınız şifreli *secret* olarak saklanır, repo public olsa bile kimse göremez.
- *Fork* yerine şablonu kullanın: GitHub, fork'larda zamanlanmış iş akışlarını kapatır.

### 2. Hetzner API anahtarı oluşturun

1. [Hetzner Cloud Console](https://console.hetzner.cloud/)'da sunucunuzun bulunduğu **projeyi** açın.
2. **Security → API tokens → Generate API token** yolunu izleyin.
3. **Read & Write** yetkisini seçin ve anahtarı kopyalayın. Hetzner bu anahtarı yalnızca bir kez gösterir.

### 3. (İsteğe bağlı, önerilir) Telegram botu kurun

Telegram olmadan da çalışır, ama ne olduğunu yalnızca **Actions** sekmesinden görebilirsiniz.

1. Telegram'da [@BotFather](https://t.me/BotFather)'a `/newbot` yazın ve adımları izleyin. Size verdiği **bot token**'ı kopyalayın.
2. Yeni botunuzu açın ve ona herhangi bir mesaj gönderin, örneğin `merhaba`.
3. Tarayıcıda `https://api.telegram.org/bot<BOT_TOKEN>/getUpdates` adresini açın (`<BOT_TOKEN>` yerine kendi token'ınızı yazın). Sonuçta `"chat":{"id":123456789` kısmını bulun ve o sayıyı kopyalayın. Bu sizin **chat ID**'nizdir.

### 4. Gizli bilgileri (secrets) ekleyin

Reponuzda **Settings → Secrets and variables → Actions → Secrets → New repository secret** yolunu izleyip şunları ekleyin:

| Ad | Değer |
|---|---|
| `HCLOUD_TOKEN` | 2. adımdaki Hetzner API anahtarı |
| `TELEGRAM_BOT_TOKEN` | 3. adımdaki bot token (isteğe bağlı) |
| `TELEGRAM_CHAT_ID` | 3. adımdaki chat ID (isteğe bağlı) |

### 5. Ayarları (variables) ekleyin

Aynı sayfada **Variables** sekmesine geçin ve her birini **New repository variable** ile ekleyin:

| Ad | Örnek | Zorunlu | Anlamı |
|---|---|---|---|
| `SERVER_NAME` | `sunucum` | evet | Sunucunuzun Hetzner Console'da görünen adı, birebir |
| `TARGET_TYPE` | `cx33` | evet | Geçmek istediğiniz paket |
| `UPGRADE_DISK` | `true` | hayır (varsayılan `false`) | `true` diski de büyütür. Bundan sonra küçük pakete **asla** dönemezsiniz. `false` disk boyutunu korur, böylece ileride küçültebilirsiniz. |
| `LOCATION` | `hel1` | hayır | Güvenlik kontrolü: ayarlıysa ve sunucu bu lokasyonda değilse iş akışı durur |
| `NOTIFY_LANG` | `tr` | hayır (varsayılan `en`) | Telegram mesajlarının dili: `en` veya `tr` |

`AUTO_UPGRADE`'i henüz eklemeyin. Onu 7. adımda ekleyeceksiniz.

### 6. Deneme yapın

1. **Actions** sekmesini açın. GitHub sorarsa **I understand my workflows, go ahead and enable them**'a tıklayın.
2. Soldan **Hetzner server upgrade**'i seçin ve **Run workflow**'a tıklayın. **Dry run** işaretli kalsın, onaylayın.

Deneme yalnızca kontrol eder, hiçbir şeyi değiştirmez. Bir dakika içinde şuna benzer bir Telegram mesajı gelmelidir:

```
🔎 Deneme başarılı ✅
Sunucu: sunucum (cx23, running, hel1)
cx33 şu an hel1'da MÜSAİT DEĞİL.
```

Hata alırsanız mesaj neyi düzeltmeniz gerektiğini söyler: yanlış sunucu adı, başka projeye ait anahtar, paket adında yazım hatası gibi.

### 7. Açın

Bir ayar daha ekleyin: `AUTO_UPGRADE` = `true`.

Hepsi bu. Artık iş akışı her 5 dakikada bir kontrol eder ve ilk fırsatta yükseltir. Duraklatmak için `AUTO_UPGRADE`'i `false` yapın ya da silin.

## Yükseltmeden sonra

İş akışı kendini kapatır. Başka bir sunucu ya da paket için tekrar kullanmak isterseniz ayarları değiştirin. Sonra **Actions → Hetzner server upgrade → ⋯ → Enable workflow** ile yeniden açın.

## Bilmeniz gerekenler

- **Yalnızca aynı mimari.** Hetzner, Intel/AMD paketleri (`cx`, `cpx`, `ccx`) kendi arasında ya da Arm paketleri (`cax`) kendi arasında değiştirebilir, ama birinden diğerine geçemez. İş akışı bunu başlamadan önce kontrol eder.
- **Yalnızca aynı lokasyon.** Hetzner sunucuyu yerinde yükseltir, başka bir lokasyona taşıyamaz.
- **Disk büyütme geri alınamaz.** `UPGRADE_DISK=true` ile disk büyür ve sunucu bir daha daha küçük diskli bir pakete dönemez.
- **Önce yedek alın.** Yükseltme Hetzner'in standart bir işlemidir ve genelde güvenlidir. Yine de her bakımda olduğu gibi önemli verilerinizin yedeğini ya da snapshot'ını alın.
- **Zamanlama gecikebilir.** GitHub yoğun olduğunda "5 dakika" 10-15 dakikaya uzayabilir.
- **60 gün hareketsizlik.** GitHub, 60 gün boyunca hiçbir değişiklik olmayan public repolarda zamanlanmış iş akışlarını kapatır. İki aydan uzun süredir bekliyorsanız küçük bir commit yapın ya da iş akışını yeniden açın.
- **Paket adları.** [Hetzner Cloud fiyatları](https://www.hetzner.com/cloud/) sayfasına bakın ya da `hcloud server-type list` komutunu çalıştırın. Adı küçük harfle yazın, örneğin `cx33` veya `cpx31`.
- **Her kopya tek sunucu için.** Birden fazla sunucuyu yükseltmek için her biri için şablondan ayrı bir kopya oluşturun.

## Geliştirme

`tests/run_tests.sh` betiği sahte bir Hetzner API'sine karşı çalıştırır. Gerçek sunucuya hiç dokunmaz. bash 4.4 veya üstü ve Python 3 gerekir. Her push'ta otomatik çalışır.

## Lisans

[MIT](LICENSE). Bu proje Hetzner'in resmî bir projesi değildir.
