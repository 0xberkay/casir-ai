<div align="center">

<img src="docs/logo.svg" width="170" alt="ÇAŞIR-AI logosu"/>

# ÇAŞIR-AI

**Dron ve yapay zekâ ile yaylada otonom çaşır mantarı arama sistemi**
*Dijital ikiz · Sentetik veri · Üç model · Mobil uygulama*

![Godot](https://img.shields.io/badge/Godot-4.7-478CBF?logo=godotengine&logoColor=white)
![Blender](https://img.shields.io/badge/Blender-5.3-E87D0D?logo=blender&logoColor=white)
![YOLO](https://img.shields.io/badge/YOLO26n-MLX-111F68)
![Android](https://img.shields.io/badge/Android-Kotlin%20%7C%20Compose-3DDC84?logo=android&logoColor=white)
![Platform](https://img.shields.io/badge/Apple%20Silicon-MLX%20%2F%20Metal-000000?logo=apple&logoColor=white)

🇹🇷 **Türkçe** · [🇬🇧 English](README.en.md)

<img src="docs/rapor/img/previews_erzurum_godot_panorama.jpg" width="100%" alt="Erzurum yaylası panoraması — Godot dijital ikizi"/>

</div>

| | |
|---|---|
| **0,86 mAP50** — YOLO26n, 2 sınıf mantar dedektörü | **%97,7** — çaşır / diğer tür ayrımı (test) |
| **97/97** — hedefli taramada kalan mantar | **~25 ms** — uçuş sırasında MLX çıkarım süresi |

---

## Proje özeti

ÇAŞIR-AI, Doğu Anadolu yaylalarında çaşır bitkisinin (*Prangos / Ferula*) kuru kökleri çevresinde çıkan çaşır mantarını bir dronun otonom olarak bulmasını hedefleyen uçtan uca bir sistemdir. Gerçek saha verisi az ve pahalı olduğu için proje önce fotogerçekçi bir **dijital ikiz** kurar; etiketli eğitim verisini bu ortamda üretir, modelleri eğitir ve arama görevinin tamamını simülasyonda test eder.

| | |
|---|---|
| **500 × 500 m** prosedürel Erzurum yaylası | **3 model:** çaşır segmentasyonu · mantar dedektörü · tür sınıflandırıcı |
| **3.300+** piksel doğru etiketli kare | **6 tür:** çaşır mantarı + 5 benzer (hedef dışı) tür |

**Çözülen problem:** Çaşır mantarı yüksek değerli, mevsimlik bir üründür. Küçük (3–20 cm), çimen arasında kısmen gizli ve benzer türlerle aynı merada yetişir; arama yavaş, yorucu ve şansa bağlıdır.

**Yaklaşım — ekolojik ipucu:** Mantar, çaşır bitkisinin kuruyan sap ve kök kalıntıları çevresinde çıkar. Dron önce yüksekten çaşır öbeklerini bulur, ardından **yalnızca bu alanlarda** alçaktan tarar. Tarama alanı yarıya iner, mantar kaçırılmaz. Desen: *"Ucuz ipucuyla daralt, pahalı modelle doğrula."*

## Sistem mimarisi

Sistem dört katmandan oluşur: istemciler, Godot çalışma zamanı, yerel yapay zekâ servisleri ve çevrim dışı içerik/eğitim hattı. Godot, Python çıkarım sürecini kendisi başlatır ve stdin/stdout üzerinden konuşur. Android uygulaması mobil köprüye TCP ile bağlanır.

<div align="center">
<img src="docs/rapor/diagrams/architecture.svg" width="92%" alt="Katmanlı sistem mimarisi şeması"/>
</div>

**Teknoloji yığını**

| Bileşen | Teknoloji | Rol |
|---|---|---|
| 3B içerik | Blender 5.3, Geometry Nodes | Arazi, bitki ve mantar modelleri, PBR dokular, GLB dışa aktarma |
| Simülasyon | Godot 4.7 (Forward+, Metal), GDScript, özel shader'lar | Dijital ikiz, dron fiziği, görev mantığı, veri üretimi |
| Nesne tespiti | Ultralytics YOLO26n → MLX | Alçak irtifada mantar kutuları (2 sınıf) |
| Segmentasyon / sınıflandırıcı | Apple MLX (özel ağlar) | Üstten çaşır maskesi; yakın bakışta tür tanıma |
| Mobil | Kotlin, Jetpack Compose, TCP soket | Canlı kamera, harita pinleri, buluntu listesi |
| Test / QA | Başsız Godot testleri, NumPy/Pillow denetimi | Kabul testleri, veri seti ve model tutarlılığı |

## Otonom arama görevi

Görev, harita oluşturucunun ürettiği çaşır bölgelerini sırayla gezer. Her bölgede ucuz ve geniş görüşlü model alanı daraltır; pahalı ve hassas modeller yalnız aday noktalarda çalışır.

<div align="center">
<img src="docs/rapor/diagrams/flight_profile.svg" width="92%" alt="Bir bölgede uçuş profili: üstten keşif, hedefli alçak tarama, yakın inceleme"/>
</div>

1. **Üstten kare** — 25 m, 70° görüş, kuzey yukarı
2. **Çaşır maskesi** — MLX segmentasyon, araziye izdüşüm
3. **Şerit tarama** — 1,12 m irtifa, 0,9 m aralık
4. **YOLO kutuları** — kare başına ~25 ms (MLX)
5. **İnceleme** — kullanıcı tespiti yakından doğrular
6. **Final raporu** — harita, liste, bölge tablosu

**Hedefli taramanın kazancı** (`verify_casir_spotting`, 3 tohum / 12 bölge): tarama, çaşır öbeklerinin 2 m çevresine odaklanır. Bölgedeki mantarların **97/97'si** taramanın içinde kaldı; taranan alan tam bölgenin **%53'üne**, tarama hattı uzunluğu **%60'ına** indi. Bölge başına çaşır tespiti 26–46 ms sürdü.

<div align="center">
<img src="docs/rapor/diagrams/targeted_scan.svg" width="92%" alt="Tam bölge taraması ile hedefli taramanın karşılaştırması"/>
</div>

**Tespitten onaya:** Her aday; onaylı çaşır, "diğer tür" veya arka plan olarak sınıflanır.

<div align="center">
<img src="docs/rapor/diagrams/decision.svg" width="78%" alt="Adayın onaylı çaşır, diğer tür veya arka plan olarak sınıflanması"/>
</div>

## Simülasyon ortamı

Ortam, Erzurum Palandöken meralarının mayıs sonu / haziran başı görünümünden esinlenir; gerçek bir konumun kopyası değildir. Arazi prosedürel üretilir, bitki örtüsü yerel floraya göre modellenir, dağılımlar seed ile tekrarlanabilir.

| Öğe | Ayrıntı |
|---|---|
| Arazi | 500 × 500 m, 1 m ızgara. Çok ölçekli gürültü, 4×4 parça, uzak dağlar 8×8 km. Raycast hatası en çok 1,5 cm |
| Ekosistem | 13 bitki taksonu, 77 varlık, 231 LOD mesh (*Festuca, Thymus, Astragalus, Rheum ribes*…). 24 m MultiMesh hücreleri |
| Çaşır | 5 varyasyon: genç rozet, çiçekli, meyveli, kuru sap, kuru kök kalıntısı. Elips biçimli bölgeler |
| Çaşır mantarı | Genç, yetişkin, yaşlı, düzensiz, küme. Şapka 3,5–18,7 cm; kuru sap/kök çevresinde 0,15–1,1 m; ~%40'ı kısmen çimen örtülü |
| Hedef dışı türler | *Melanoleuca cognata, Lycoperdon pratense, Entoloma sericeum, Hygrocybe conica, Clitocybe rivulosa* — her biri kendi habitatı, 19 model varyasyonu |
| Diğer | 317 m dere, kaya çıkıntıları, hayvan patikaları, tezek; çam, ardıç, kavak, söğüt |

<div align="center">
<img src="docs/rapor/img/previews_erzurum_godot_close_casir.jpg" width="49%" alt="Çağır mantarı yakın planı"/>
<img src="docs/rapor/img/previews_godot_drone_chase.jpg" width="49%" alt="Survey dronu, takip kamerası"/>
<br/>
<img src="docs/rapor/img/previews_godot_closeup.jpg" width="49%" alt="Çiçekli çaşır bitkisi"/>
<img src="docs/rapor/img/previews_other_mushrooms_godot_lineup.jpg" width="49%" alt="Hedef dışı 5 mantar türü"/>
</div>

## Sentetik veri: Dataset Studio

Dataset Studio, simülasyonun içinden aynı kamera ayarlarına sahip iki SubViewport kullanır: biri RGB görüntüyü, diğeri kayıpsız instance maskesini çizer. YOLO kutuları maskedeki görünür piksellerden hesaplanır — kısmen çimen arkasındaki mantar doğru kutulanır, tamamen gizlenen mantar etiketlenmez.

<div align="center">
<img src="docs/rapor/diagrams/data_pipeline.svg" width="92%" alt="Veri üretim hattı şeması"/>
<br/>
<img src="docs/rapor/img/datasets_pilot-100_qa_examples.jpg" width="70%" alt="RGB kareler ve instance maskelerinden hesaplanan YOLO kutuları"/>
</div>

- Seed tabanlı: aynı seed aynı sahneyi üretir; üretim duraklatılıp sürdürülebilir.
- Karelerin %25'i mantarsız negatif örnektir. Kamera yüksekliği, eğim ve bitki yoğunluğu ayarlanabilir.
- **1.000 kare, M3'te 66,5 saniyede** üretilir (~15 kare/sn). QA: 1.100 farklı sahne seed'i, tüm kutular maskeyle eşleşti. Örtülme testi: açıkta 670, alfa kesimli örtücü arkasında 412, arazi altında 0 görünür piksel.

**Veri setleri**

| Veri seti | Amaç | Kare | Sınıflar |
|---|---|---|---|
| pilot-100 | Hattın doğrulanması | 100 | mantar |
| dataset-1000 | Tek sınıflı dedektör | 1.000 | mantar (3.981 kutu) |
| dataset-2cls-1000 | İki sınıflı dedektör | 1.000 | mantar, diğer mantar |
| dataset-2cls-close | Yakın bakış irtifası (0,45–1,4 m) | 700 | mantar, diğer mantar |
| dataset-2cls-species | Her karede 1–6 hedef dışı tür | 400 | mantar, diğer mantar |
| casir-aerial | Üstten çaşır segmentasyonu (12 tohum) | 192 | çaşır maskesi |

## Model performansları

### Mantar dedektörü: YOLO11n → YOLO26n → YOLO26n (2 sınıf)

<div align="center">
<img src="docs/rapor/charts/yolo_compare.png" width="72%" alt="YOLO modelleri test seti karşılaştırması"/>
</div>

| Model | Precision | Recall | mAP50 | mAP50-95 |
|---|---|---|---|---|
| YOLO11n (tek sınıf) | 0,914 | 0,684 | 0,750 | 0,452 |
| YOLO26n (tek sınıf) | 0,833 | 0,701 | 0,747 | 0,525 |
| **YOLO26n (2 sınıf) · çaşır** | **0,917** | **0,824** | **0,865** | **0,733** |
| YOLO26n (2 sınıf) · diğer | 0,831 | 0,799 | 0,857 | 0,671 |

<div align="center">
<img src="docs/rapor/charts/train_curves.png" width="72%" alt="16 epoch boyunca doğrulama mAP50-95"/>
</div>

Hedef dışı türleri ayrı sınıf olarak eklemek ve yakın bakış karelerini veri setine katmak, çaşır recall'unu 0,70 → 0,82, mAP50-95'i 0,53 → 0,73 çıkardı. PyTorch ağırlığının MLX'e dönüşümünde 24 test karesindeki 103 tespitin tamamı eşleşti (skor farkı ~0, ortalama merkez kayması 0,12 px).

**Onay eşiği:** 0,65 eşikte yanlış pozitiflerin hepsi çaşır yaprağı/kuru sap üzerindeydi (güven ≤ 0,86); doğru tespitlerin hepsi ≥ 0,87 idi. Eşik 0,87'ye çıkarılınca kesinlik %29 → %91 yükseldi, bulunan mantar sayısı değişmedi.

<div align="center">
<img src="docs/rapor/charts/threshold.png" width="64%" alt="Onay eşiğinin kesinliğe etkisi"/>
</div>

### Tür sınıflandırıcı (MLX, 64 px kırpıntı, 7 sınıf)

<div align="center">
<img src="docs/rapor/charts/species_recall.png" width="72%" alt="Tür başına recall, test seti (936 kırpıntı)"/>
</div>

| Metrik (test) | Değer | | Metrik (test) | Değer |
|---|---|---|---|---|
| Doğruluk | %96,1 | | Çaşır / diğer ayrımı | %97,7 |
| Dengeli doğruluk | %97,5 | | Mantarın korunması | %99,8 |
| Arka plan reddi | %99,0 | | | |

Sınıflandırıcı, YOLO'nun bulduğu adayların yakın kırpıntılarında çalışır. "Arka plan" sınıfı çiçek, taş, tezek ve yaprak gibi yanlış kutuları eler.

### Çaşır segmentasyonu (MLX, 256 × 256 üstten kare)

| Bölüm | Precision | Recall | F2 | IoU |
|---|---|---|---|---|
| Doğrulama (32 kare) | 0,577 | 0,902 | 0,811 | 0,543 |
| Test (32 kare, yeni tohumlar) | 0,525 | 0,915 | 0,797 | 0,500 |

Model bilinçli olarak recall öncelikli (F2) ayarlandı: bir çaşır öbeğini kaçırmak, çevresindeki mantarları da kaçırmak demektir; fazladan işaretlenen alan ise yalnızca biraz daha uzun tarama demektir.

### Çalışma zamanı performansı (Apple M3)

<div align="center">
<img src="docs/rapor/charts/latency.png" width="49%" alt="Kare başına YOLO çıkarım süresi"/>
<img src="docs/rapor/charts/fps.png" width="49%" alt="Simülasyon FPS, 1600×900"/>
</div>

MLX geçişi, uçuş sırasında çıkarımı PyTorch CPU yoluna göre ~1,9 kat hızlandırdı (48,0 → 25,3 ms). Aynı entegrasyon testinde YOLO26n + MLX, 128 karede 2 onaylı tespit üretti (hata 0,4 cm ve 11,6 cm); eski YOLO11n + CPU 0 tespit üretti. Simülasyon FPS (presetler): yer 51,5 · eğik 54,4 · manzara 71,1 · üstten 91,1.

<div align="center">
<img src="docs/rapor/img/yolo_frame.jpg" width="70%" alt="Uçuş sırasında YOLO kutuları ve tür etiketi"/>
</div>

## Mobil uygulama: ÇAŞIR-AI Companion

Android uygulaması (Kotlin + Jetpack Compose), PC'deki simülasyonun mobil köprüsüne LAN veya USB üzerinden TCP ile bağlanır. Görüntüler Android emülatöründe, canlı bir otonom arama sırasında alınmıştır.

<table>
<tr>
<td align="center"><img src="docs/rapor/img/mobile/kamera_dron.jpg" width="230" alt="Dron kamerası, YOLO kutuları ve görev durumu"/><br/><b>Kamera · Dron (AI)</b><br/>Dronun kamerası, YOLO kutuları ve görev durumu</td>
<td align="center"><img src="docs/rapor/img/mobile/kamera_godot.jpg" width="230" alt="Godot takip kamerası ve mini harita"/><br/><b>Kamera · Godot ekranı</b><br/>Simülasyonun takip kamerası ve mini harita</td>
</tr>
<tr>
<td align="center"><img src="docs/rapor/img/mobile/harita.jpg" width="230" alt="Arazi haritası ve onaylı mantar pinleri"/><br/><b>Harita</b><br/>Arazi haritası, dron ve onaylı mantar pinleri</td>
<td align="center"><img src="docs/rapor/img/mobile/liste.jpg" width="230" alt="Buluntu listesi: koordinat, bölge, güven"/><br/><b>Liste</b><br/>Koordinat, bölge, gözlem sayısı ve güven</td>
</tr>
</table>

Görev öncesinde harita oluşturucu ile tohum, çaşır bölgesi sayısı, bölge büyüklüğü ve mantar sıklığı seçilir.

<div align="center">
<img src="docs/rapor/img/previews_zones_1_setup.jpg" width="49%" alt="Harita oluşturucu: tohum ve bölge ayarları"/>
<img src="docs/rapor/img/previews_report_4_report_reviewed.jpg" width="49%" alt="Final görev raporu, kullanıcı incelemesinden sonra"/>
</div>

Görev bitince rapor ekranı onaylı tespitleri, bölge tablosunu ve uçuş istatistiklerini gösterir. Kullanıcı her tespite kamerayla yaklaşıp *"mantar / mantar değil"* kararı verir; kararlar görev JSON'una yazılır, böylece yanlış pozitifler bir sonraki eğitim için zor negatif veri olarak toplanır.

## Sınırlamalar ve yol haritası

**Bugünkü sınırlamalar**
- Tüm modeller sentetik veriyle eğitildi; raporlanan metrikler simülasyon test setlerine aittir. Gerçek dron görüntüsünde performans henüz ölçülmedi — **sim-to-real farkı** en büyük risktir.
- Çaşır ve mantar modelleri temsilidir; tür doğrulaması saha fotoğraflarıyla yapılmadı. Sahnedeki şapka ölçüleri gerçek tür ölçüsü değildir, ekolojik dağılım bilimsel tahmin değildir.
- Çaşır segmentasyonunun kesinliği orta düzeydedir (~0,52); recall yüksek tutulduğu için güvenli, ancak tarama alanı daha da daraltılabilir.

> ⚠️ **Güvenlik:** Sistem yalnızca görüntüye dayalı tür tahmini yapar. Yenilebilirlik kararı için kullanılamaz. Toplanan mantar mutlaka bir uzmana gösterilmelidir.

**Sonraki adımlar**

| # | Adım | Beklenen çıktı |
|---|---|---|
| 1 | Gerçek saha uçuşları (3–10 m) | 500–1.000 gerçek kare; sentetik + gerçek karma eğitim, sim-to-real ölçümü |
| 2 | Domain randomization ve görüntü bozulmaları | Işık, bulanıklık, sensör gürültüsü çeşitliliğiyle daha dayanıklı modeller |
| 3 | İnsan geri bildirimiyle yeniden eğitim | Rapor ekranındaki "mantar değil" kararlarından zor negatif veri seti |
| 4 | Uçta çalıştırma | Modellerin dron bilgisayarına (Jetson / mobil NPU) taşınması |
| 5 | Gerçek dron entegrasyonu | Görev planlayıcının MAVLink / PX4 uçuş kontrolcüsüne bağlanması |
| 6 | 370 türlük genel tanıma modeli | Hattın 3. aşamasına ConvNeXt-Tiny tür modeli |

## Başlangıç

**Gereksinimler:** Godot 4.7 · Git LFS (`.blend` ve model ağırlıkları) · Apple Silicon + Python 3.12/3.13 (MLX çıkarımı için) · Blender 5.3 (içerik üretimi için, opsiyonel) · Android Studio (mobil uygulama için, opsiyonel)

```bash
git clone https://github.com/0xberkay/casir-ai.git
cd casir-ai
git lfs pull
```

**Simülasyonu çalıştırma:** Projeyi Godot 4.7 ile açın (`project.godot`), ana sahne `scenes/Main.tscn`. Komut satırı argümanları:

```bash
godot --path .                       # interaktif
godot --path . -- --auto-survey      # YOLO dron taramasını başlat
godot --path . -- --aerial-survey    # 25 m'den üstten başlayıp rotayı türet
godot --path . -- --seed=1907 --zones=5 --rarity=Orta
godot --path . -- --benchmark        # FPS ölçümü -> docs/perf_results.json
godot --path . -- --capture          # preset ekran görüntüleri -> previews/
```

**Testler (başsız):**

```bash
godot --headless --path . -s tests/verify_phase1.gd
godot --headless --path . -s tests/verify_erzurum.gd
godot --headless --path . -s tests/verify_casir_spotting.gd
godot --headless --path . -s tests/verify_yolo_survey.gd
godot --headless --path . -s tests/verify_zones.gd
godot --headless --path . -s tests/verify_dataset_occlusion.gd
godot --headless --path . -s tests/verify_inspection_flight.gd
godot --headless --path . -s tests/verify_close_classification.gd
godot --headless --path . -s tests/verify_minimap_teleport.gd
```

**Python araçları** (`tools/`): YOLO eğitimi (`train_mushroom_yolo.py`), MLX dönüşümü (`convert_yolo26_mlx.py`), MLX çıkarımı (`serve_mushroom_mlx.py`, Godot tarafından otomatik başlatılır), tür sınıflandırıcı (`train_species_mlx.py`, `species_mlx.py`), çaşır segmentasyonu (`train_casir_mlx.py`, `serve_casir_mlx.py`), veri seti doğrulama (`verify_dataset.py`). Çıkarım hizmetleri Godot survey'i tarafından başlatılıp durdurulur; elle çalıştırma gerekmez.

**Mobil uygulama:**

```bash
cd android-app
./gradlew assembleDebug
./mobile_forward.sh   # USB: adb reverse ile köprü portunu telefona açar
```

## Proje yapısı

```
scenes/      Ana sahne ve alt sahneler (Main, Drone, Environment, DatasetStudio)
scripts/     Görev mantığı: autonomy/ (tarama, tespit), drone/, ml/, mobile/, ui/, dataset/
shaders/     Arazi, bitki, su ve rotor shader'ları
assets/      GLB modeller, PBR dokular, arazi verisi, sesler (.import dosyaları dahil)
blender/     Blender sahneleri ve prosedürel üretim script'leri (scripts/)
sources/     PolyHaven ham kaynakları (CC0)
tools/       Python eğitim/çıkarım araçları, doku üretimi
models/      Eğitilmiş YOLO ve MLX modelleri + metrikler (Git LFS)
tests/       Başsız kabul testleri ve önizleme sahneleri
android-app/ Kotlin / Jetpack Compose companion uygulaması
docs/        Lisanslar, performans JSON'ları, proje raporu (rapor/, PDF)
datasets/    Sentetik veri seti çıktıları (repo dışı, .gitignore'lu)
previews/    Üretilmiş ekran görüntüleri (repo dışı, .gitignore'lu)
```

## Bitki ve tür galerisi

Çağır bitkisi ve yayla florası yakın planları; hedef dışı mantar türlerinin saha görünümleri. Tüm görseller Godot dijital ikizinden alınmıştır.

### Çaşır ve yayla bitkileri

<table>
<tr>
<td align="center"><img src="docs/rapor/img/previews_erzurum_godot_close_casir.jpg" width="430" alt="Çağır bitkisi"/><br/><b>Çağır</b> (<i>Prangos / Ferula</i>) — çiçekli öbek, yakın plan</td>
<td align="center"><img src="docs/img/achillea.jpg" width="430" alt="Achillea bitkisi"/><br/><b>Achillea</b> (civanperçemi)</td>
</tr>
<tr>
<td align="center"><img src="docs/img/astragalus.jpg" width="430" alt="Astragalus bitkisi"/><br/><b>Astragalus</b> (geven)</td>
<td align="center"><img src="docs/img/centaurea.jpg" width="430" alt="Centaurea bitkisi"/><br/><b>Centaurea</b> (peygamber çiçeği)</td>
</tr>
<tr>
<td align="center"><img src="docs/img/rheum.jpg" width="430" alt="Rheum ribes bitkisi"/><br/><b>Rheum ribes</b> (ışgın)</td>
<td align="center"><img src="docs/img/thymus.jpg" width="430" alt="Thymus bitkisi"/><br/><b>Thymus</b> (kekik)</td>
</tr>
<tr>
<td align="center" colspan="2"><img src="docs/img/plant.jpg" width="430" alt="Bitki yakın planı"/><br/><b>Bitki yakın planı</b> — Faz 1 sahnesi</td>
</tr>
</table>

### Hedef dışı mantar türleri

<table>
<tr>
<td align="center"><img src="docs/img/melanoleuca_cognata.jpg" width="430" alt="Melanoleuca cognata"/><br/><b><i>Melanoleuca cognata</i></b> — saha görünümü</td>
<td align="center"><img src="docs/img/lycoperdon_pratense.jpg" width="430" alt="Lycoperdon pratense"/><br/><b><i>Lycoperdon pratense</i></b> — saha görünümü</td>
</tr>
<tr>
<td align="center"><img src="docs/img/entoloma_sericeum.jpg" width="430" alt="Entoloma sericeum"/><br/><b><i>Entoloma sericeum</i></b> — saha görünümü</td>
<td align="center"><img src="docs/img/hygrocybe_conica.jpg" width="430" alt="Hygrocybe conica"/><br/><b><i>Hygrocybe conica</i></b> — saha görünümü</td>
</tr>
<tr>
<td align="center" colspan="2"><img src="docs/img/clitocybe_rivulosa.jpg" width="430" alt="Clitocybe rivulosa"/><br/><b><i>Clitocybe rivulosa</i></b> — saha görünümü</td>
</tr>
</table>

## Doğrulama ve lisanslar

Her aşama için başsız Godot testleri bulunur: arazi ve collision kabulü, bölge/tarama planı, çaşır tespit kapsaması, YOLO uçuş testi, yakın sınıflandırma ve veri seti örtülmesi. Ham ölçümler `docs/*.json` ve `models/*/metrics.json` dosyalarındadır. Grafikler `docs/rapor/make_charts.py`, diyagramlar `make_diagrams.py` ile üretilmiştir. Tüm metrikler Apple M3 (16 GB) üzerinde, sentetik test setlerinde ölçülmüştür.

Kod lisansı: **[LICENSE](LICENSE)** (Apache-2.0) ve **[NOTICE](NOTICE)**. Asset lisansları (PolyHaven CC0 vb. atıflar) için bkz. **[docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md)**. Tam proje raporu: **[docs/rapor/rapor.html](docs/rapor/rapor.html)** ve **[docs/CASIR_AI_Proje_Raporu.pdf](docs/CASIR_AI_Proje_Raporu.pdf)**.
