<div align="center">

<img src="docs/rapor/img/previews_logo-concepts_logo-1024.png" width="180" alt="ÇAŞIR-AI logosu"/>

# ÇAŞIR-AI

**Dron ve yapay zekâ ile yaylada otonom çaşır mantarı arama sistemi**
*Dijital ikiz · Sentetik veri · Üç model · Mobil uygulama*

![Godot](https://img.shields.io/badge/Godot-4.7-478CBF?logo=godotengine&logoColor=white)
![Blender](https://img.shields.io/badge/Blender-5.3-E87D0D?logo=blender&logoColor=white)
![YOLO](https://img.shields.io/badge/YOLO26n-MLX-111F68)
![Android](https://img.shields.io/badge/Android-Kotlin%20%7C%20Compose-3DDC84?logo=android&logoColor=white)
![Platform](https://img.shields.io/badge/Apple%20Silicon-MLX%20%2F%20Metal-000000?logo=apple&logoColor=white)

[Türkçe](#türkçe) · [English](#english)

<img src="docs/rapor/img/previews_erzurum_godot_panorama.jpg" width="100%" alt="Erzurum yaylası panoraması — Godot dijital ikizi"/>

</div>

| | |
|---|---|
| **0,86 mAP50** — YOLO26n, 2 sınıf mantar dedektörü | **%97,7** — çaşır / diğer tür ayrımı (test) |
| **97/97** — hedefli taramada kalan mantar | **~25 ms** — uçuş sırasında MLX çıkarım süresi |

---

<a name="türkçe"></a>

## 🇹🇷 Türkçe

### Proje özeti

ÇAŞIR-AI, Doğu Anadolu yaylalarında çaşır bitkisinin (*Prangos / Ferula*) kuru kökleri çevresinde çıkan çaşır mantarını bir dronun otonom olarak bulmasını hedefleyen uçtan uca bir sistemdir. Gerçek saha verisi az ve pahalı olduğu için proje önce fotogerçekçi bir **dijital ikiz** kurar; etiketli eğitim verisini bu ortamda üretir, modelleri eğitir ve arama görevinin tamamını simülasyonda test eder.

| | |
|---|---|
| **500 × 500 m** prosedürel Erzurum yaylası | **3 model:** çaşır segmentasyonu · mantar dedektörü · tür sınıflandırıcı |
| **3.300+** piksel doğru etiketli kare | **6 tür:** çaşır mantarı + 5 benzer (hedef dışı) tür |

**Çözülen problem:** Çaşır mantarı yüksek değerli, mevsimlik bir üründür. Küçük (3–20 cm), çimen arasında kısmen gizli ve benzer türlerle aynı merada yetişir; arama yavaş, yorucu ve şansa bağlıdır.

**Yaklaşım — ekolojik ipucu:** Mantar, çaşır bitkisinin kuruyan sap ve kök kalıntıları çevresinde çıkar. Dron önce yüksekten çaşır öbeklerini bulur, ardından **yalnızca bu alanlarda** alçaktan tarar. Tarama alanı yarıya iner, mantar kaçırılmaz. Desen: *"Ucuz ipucuyla daralt, pahalı modelle doğrula."*

### Sistem mimarisi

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

### Otonom arama görevi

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

### Simülasyon ortamı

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

### Sentetik veri: Dataset Studio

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

### Model performansları

#### Mantar dedektörü: YOLO11n → YOLO26n → YOLO26n (2 sınıf)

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

#### Tür sınıflandırıcı (MLX, 64 px kırpıntı, 7 sınıf)

<div align="center">
<img src="docs/rapor/charts/species_recall.png" width="72%" alt="Tür başına recall, test seti (936 kırpıntı)"/>
</div>

| Metrik (test) | Değer | | Metrik (test) | Değer |
|---|---|---|---|---|
| Doğruluk | %96,1 | | Çaşır / diğer ayrımı | %97,7 |
| Dengeli doğruluk | %97,5 | | Mantarın korunması | %99,8 |
| Arka plan reddi | %99,0 | | | |

Sınıflandırıcı, YOLO'nun bulduğu adayların yakın kırpıntılarında çalışır. "Arka plan" sınıfı çiçek, taş, tezek ve yaprak gibi yanlış kutuları eler.

#### Çaşır segmentasyonu (MLX, 256 × 256 üstten kare)

| Bölüm | Precision | Recall | F2 | IoU |
|---|---|---|---|---|
| Doğrulama (32 kare) | 0,577 | 0,902 | 0,811 | 0,543 |
| Test (32 kare, yeni tohumlar) | 0,525 | 0,915 | 0,797 | 0,500 |

Model bilinçli olarak recall öncelikli (F2) ayarlandı: bir çaşır öbeğini kaçırmak, çevresindeki mantarları da kaçırmak demektir; fazladan işaretlenen alan ise yalnızca biraz daha uzun tarama demektir.

#### Çalışma zamanı performansı (Apple M3)

<div align="center">
<img src="docs/rapor/charts/latency.png" width="49%" alt="Kare başına YOLO çıkarım süresi"/>
<img src="docs/rapor/charts/fps.png" width="49%" alt="Simülasyon FPS, 1600×900"/>
</div>

MLX geçişi, uçuş sırasında çıkarımı PyTorch CPU yoluna göre ~1,9 kat hızlandırdı (48,0 → 25,3 ms). Aynı entegrasyon testinde YOLO26n + MLX, 128 karede 2 onaylı tespit üretti (hata 0,4 cm ve 11,6 cm); eski YOLO11n + CPU 0 tespit üretti. Simülasyon FPS (presetler): yer 51,5 · eğik 54,4 · manzara 71,1 · üstten 91,1.

<div align="center">
<img src="docs/rapor/img/yolo_frame.jpg" width="70%" alt="Uçuş sırasında YOLO kutuları ve tür etiketi"/>
</div>

### Mobil uygulama: ÇAŞIR-AI Companion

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

### Sınırlamalar ve yol haritası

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

### Başlangıç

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

### Proje yapısı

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

### Doğrulama ve lisanslar

Her aşama için başsız Godot testleri bulunur: arazi ve collision kabulü, bölge/tarama planı, çaşır tespit kapsaması, YOLO uçuş testi, yakın sınıflandırma ve veri seti örtülmesi. Ham ölçümler `docs/*.json` ve `models/*/metrics.json` dosyalarındadır. Grafikler `docs/rapor/make_charts.py`, diyagramlar `make_diagrams.py` ile üretilmiştir. Tüm metrikler Apple M3 (16 GB) üzerinde, sentetik test setlerinde ölçülmüştür.

Asset lisansları (PolyHaven CC0 vb. atıflar) için bkz. **[docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md)**. Tam proje raporu: **[docs/rapor/rapor.html](docs/rapor/rapor.html)** ve **[docs/CASIR_AI_Proje_Raporu.pdf](docs/CASIR_AI_Proje_Raporu.pdf)**.

---

<a name="english"></a>

## 🇬🇧 English

### Project summary

ÇAŞIR-AI is an end-to-end system that enables a drone to autonomously find the çaşır mushroom (*Prangos / Ferula* roots) in the high pastures of Eastern Anatolia. Since real field data is scarce and expensive, the project first builds a photorealistic **digital twin**, generates labeled training data inside it, trains the models, and tests the full search mission in simulation.

| | |
|---|---|
| **500 × 500 m** procedural Erzurum pasture | **3 models:** çaşır segmentation · mushroom detector · species classifier |
| **3,300+** pixel-accurate labeled frames | **6 species:** çaşır mushroom + 5 look-alike (non-target) species |

**Problem:** The çaşır mushroom is a valuable seasonal product. It is small (3–20 cm), partially hidden in grass, and grows alongside look-alike species — searching is slow, tiring and luck-dependent.

**Approach — ecological cue:** The mushroom fruits around the drying stems and root remnants of the çaşır plant. The drone first spots çaşır stands from above, then scans **only those areas** at low altitude. The scanned area halves and no mushroom is missed. Pattern: *"narrow down with a cheap cue, verify with an expensive model."*

### System architecture

The system has four layers: clients, the Godot runtime, local AI services, and the offline content/training pipeline. Godot spawns the Python inference processes itself and talks over stdin/stdout. The Android app connects to the mobile bridge over TCP.

<div align="center">
<img src="docs/rapor/diagrams/architecture.svg" width="92%" alt="Layered system architecture diagram"/>
</div>

| Component | Technology | Role |
|---|---|---|
| 3D content | Blender 5.3, Geometry Nodes | Terrain, plant and mushroom models, PBR textures, GLB export |
| Simulation | Godot 4.7 (Forward+, Metal), GDScript, custom shaders | Digital twin, drone physics, mission logic, data generation |
| Detection | Ultralytics YOLO26n → MLX | Mushroom boxes at low altitude (2 classes) |
| Segmentation / classifier | Apple MLX (custom networks) | Overhead çaşır mask; close-range species recognition |
| Mobile | Kotlin, Jetpack Compose, TCP socket | Live camera, map pins, find list |
| Test / QA | Headless Godot tests, NumPy/Pillow checks | Acceptance tests, dataset & model consistency |

### Autonomous search mission

The mission visits the çaşır zones produced by the map generator in order. In each zone a cheap, wide-view model narrows the area; expensive, precise models run only on candidate spots.

<div align="center">
<img src="docs/rapor/diagrams/flight_profile.svg" width="92%" alt="Flight profile in a zone: overhead reconnaissance, targeted low scan, close inspection"/>
</div>

1. **Overhead frame** — 25 m, 70° FOV, north up
2. **Çaşır mask** — MLX segmentation, projected onto terrain
3. **Strip scan** — 1.12 m altitude, 0.9 m spacing
4. **YOLO boxes** — ~25 ms per frame (MLX)
5. **Inspection** — user verifies detections up close
6. **Final report** — map, list, zone table

**Gain of targeted scanning** (`verify_casir_spotting`, 3 seeds / 12 zones): the scan focuses on a 2 m buffer around çaşır stands. **97/97** mushrooms stayed inside the scan; the scanned area dropped to **53%** of the zone and the scan-line length to **60%**. Çaşır spotting took 26–46 ms per zone.

<div align="center">
<img src="docs/rapor/diagrams/targeted_scan.svg" width="92%" alt="Full-zone scan vs. targeted scan comparison"/>
</div>

<div align="center">
<img src="docs/rapor/diagrams/decision.svg" width="78%" alt="Candidate classified as confirmed çaşır, other species, or background"/>
</div>

### Simulation environment

The setting is inspired by the late-May / early-June look of the Erzurum Palandöken pastures; it is not a copy of a real location. Terrain is procedural, vegetation is modeled after local flora taxa, and distributions are seed-deterministic.

| Element | Detail |
|---|---|
| Terrain | 500 × 500 m, 1 m grid. Multi-scale domain-warped noise, 4×4 chunks, 8×8 km distant mountains. Max raycast error 1.5 cm |
| Ecosystem | 13 plant taxa, 77 assets, 231 LOD meshes (*Festuca, Thymus, Astragalus, Rheum ribes*…). 24 m MultiMesh cells |
| Çaşır plant | 5 variants: young rosette, flowering, fruiting, dry stalk, dry root remnant. Elliptical stands |
| Çaşır mushroom | Young, adult, old, irregular, cluster. Cap 3.5–18.7 cm; 0.15–1.1 m around dry stalk/root; ~40% partially grass-covered |
| Non-target species | *Melanoleuca cognata, Lycoperdon pratense, Entoloma sericeum, Hygrocybe conica, Clitocybe rivulosa* — each with its own habitat, 19 model variants |
| Other | 317 m stream, rock outcrops, animal trails, dung; pine, juniper, poplar, willow |

<div align="center">
<img src="docs/rapor/img/previews_erzurum_godot_close_casir.jpg" width="49%" alt="Çaşır mushroom close-up"/>
<img src="docs/rapor/img/previews_godot_drone_chase.jpg" width="49%" alt="Survey drone, chase camera"/>
<br/>
<img src="docs/rapor/img/previews_godot_closeup.jpg" width="49%" alt="Flowering çaşır plant"/>
<img src="docs/rapor/img/previews_other_mushrooms_godot_lineup.jpg" width="49%" alt="5 non-target mushroom species"/>
</div>

### Synthetic data: Dataset Studio

Dataset Studio uses two SubViewports with identical camera settings inside the simulation: one renders the RGB image, the other a lossless instance mask. YOLO boxes are computed from visible mask pixels — a mushroom partly behind grass gets a correct box, a fully occluded one gets no label.

<div align="center">
<img src="docs/rapor/diagrams/data_pipeline.svg" width="92%" alt="Data generation pipeline diagram"/>
<br/>
<img src="docs/rapor/img/datasets_pilot-100_qa_examples.jpg" width="70%" alt="RGB frames with YOLO boxes computed from instance masks"/>
</div>

- Seed-based: the same seed produces the same scene; generation can pause and resume.
- 25% of frames are mushroom-free negatives. Camera height, pitch and plant density are adjustable.
- **1,000 frames in 66.5 s** on an M3 (~15 fps). QA: 1,100 distinct scene seeds, all boxes matched the mask. Occlusion test: 670 visible in the open, 412 behind alpha-cutout occluders, 0 under terrain.

**Datasets**

| Dataset | Purpose | Frames | Classes |
|---|---|---|---|
| pilot-100 | Pipeline verification | 100 | mushroom |
| dataset-1000 | Single-class detector | 1,000 | mushroom (3,981 boxes) |
| dataset-2cls-1000 | Two-class detector | 1,000 | mushroom, other mushroom |
| dataset-2cls-close | Close-range altitude (0.45–1.4 m) | 700 | mushroom, other mushroom |
| dataset-2cls-species | 1–6 non-target species per frame | 400 | mushroom, other mushroom |
| casir-aerial | Overhead çaşır segmentation (12 seeds) | 192 | çaşır mask |

### Model performance

#### Detector: YOLO11n → YOLO26n → YOLO26n (2 classes)

<div align="center">
<img src="docs/rapor/charts/yolo_compare.png" width="72%" alt="YOLO model comparison on the test set"/>
</div>

| Model | Precision | Recall | mAP50 | mAP50-95 |
|---|---|---|---|---|
| YOLO11n (single class) | 0.914 | 0.684 | 0.750 | 0.452 |
| YOLO26n (single class) | 0.833 | 0.701 | 0.747 | 0.525 |
| **YOLO26n (2 classes) · çaşır** | **0.917** | **0.824** | **0.865** | **0.733** |
| YOLO26n (2 classes) · other | 0.831 | 0.799 | 0.857 | 0.671 |

<div align="center">
<img src="docs/rapor/charts/train_curves.png" width="72%" alt="Validation mAP50-95 over 16 epochs"/>
</div>

Adding non-target species as a separate class and adding close-range frames lifted çaşır recall from 0.70 → 0.82 and mAP50-95 from 0.53 → 0.73. Converting the PyTorch weights to MLX matched all 103 detections on 24 test frames (score diff ~0, mean center shift 0.12 px).

**Confirmation threshold:** at 0.65, every false positive sat on a çaşır leaf or dry stalk (confidence ≤ 0.86); every true detection was ≥ 0.87. Raising the threshold to 0.87 lifted precision from 29% → 91% with no change in finds.

<div align="center">
<img src="docs/rapor/charts/threshold.png" width="64%" alt="Effect of the confirmation threshold on precision"/>
</div>

#### Species classifier (MLX, 64 px crops, 7 classes)

<div align="center">
<img src="docs/rapor/charts/species_recall.png" width="72%" alt="Per-species recall on the test set (936 crops)"/>
</div>

| Metric (test) | Value | | Metric (test) | Value |
|---|---|---|---|---|
| Accuracy | 96.1% | | Çaşır / other separation | 97.7% |
| Balanced accuracy | 97.5% | | Mushroom kept | 99.8% |
| Background rejected | 99.0% | | | |

The classifier runs on close crops of YOLO candidates. The "background" class filters false boxes such as flowers, stones, dung and leaves.

#### Çaşır segmentation (MLX, 256 × 256 overhead frames)

| Split | Precision | Recall | F2 | IoU |
|---|---|---|---|---|
| Validation (32 frames) | 0.577 | 0.902 | 0.811 | 0.543 |
| Test (32 frames, new seeds) | 0.525 | 0.915 | 0.797 | 0.500 |

The model is deliberately recall-first (F2): missing a çaşır stand means missing its mushrooms, while an over-marked area only means a slightly longer scan.

#### Runtime performance (Apple M3)

<div align="center">
<img src="docs/rapor/charts/latency.png" width="49%" alt="YOLO inference time per frame"/>
<img src="docs/rapor/charts/fps.png" width="49%" alt="Simulation FPS at 1600×900"/>
</div>

The MLX port sped up in-flight inference ~1.9× over the PyTorch CPU path (48.0 → 25.3 ms). In the same integration test, YOLO26n + MLX produced 2 confirmed detections in 128 frames (errors 0.4 cm and 11.6 cm); the old YOLO11n + CPU produced 0. Simulation FPS by preset: ground 51.5 · oblique 54.4 · vista 71.1 · topdown 91.1.

<div align="center">
<img src="docs/rapor/img/yolo_frame.jpg" width="70%" alt="YOLO boxes and species label during flight"/>
</div>

### Mobile app: ÇAŞIR-AI Companion

The Android app (Kotlin + Jetpack Compose) connects to the PC simulation's mobile bridge over TCP, via LAN or USB. Screenshots were taken in the Android emulator during a live autonomous search.

<table>
<tr>
<td align="center"><img src="docs/rapor/img/mobile/kamera_dron.jpg" width="230" alt="Drone camera with YOLO boxes and mission status"/><br/><b>Camera · Drone (AI)</b><br/>Drone camera, YOLO boxes and mission status</td>
<td align="center"><img src="docs/rapor/img/mobile/kamera_godot.jpg" width="230" alt="Godot chase camera and mini-map"/><br/><b>Camera · Godot screen</b><br/>Simulation chase camera and mini-map</td>
</tr>
<tr>
<td align="center"><img src="docs/rapor/img/mobile/harita.jpg" width="230" alt="Terrain map with drone and confirmed mushroom pins"/><br/><b>Map</b><br/>Terrain map, drone and confirmed mushroom pins</td>
<td align="center"><img src="docs/rapor/img/mobile/liste.jpg" width="230" alt="Find list: coordinates, zone, confidence"/><br/><b>List</b><br/>Coordinates, zone, observation count and confidence</td>
</tr>
</table>

Before a mission, the map generator lets you pick the seed, çaşır zone count, zone size and mushroom density.

<div align="center">
<img src="docs/rapor/img/previews_zones_1_setup.jpg" width="49%" alt="Map generator: seed and zone settings"/>
<img src="docs/rapor/img/previews_report_4_report_reviewed.jpg" width="49%" alt="Final mission report after user review"/>
</div>

When the mission ends, the report screen shows confirmed detections, the zone table and flight statistics. The user approaches each detection with the camera and decides *"mushroom / not a mushroom"*; decisions are written to the mission JSON so false positives become hard-negative training data.

### Limitations and roadmap

**Current limitations**
- All models were trained on synthetic data; reported metrics belong to simulation test sets. Performance on real drone imagery is not measured yet — the **sim-to-real gap** is the biggest risk.
- Çaşır and mushroom models are representations; species were not validated against field photos. In-scene cap sizes are not real species sizes, and the ecological distribution is not a scientific estimate.
- Çaşır segmentation precision is moderate (~0.52); recall-first tuning keeps it safe, but the scanned area could be narrowed further.

> ⚠️ **Safety:** The system only predicts species from imagery. It must not be used to decide edibility. Always show collected mushrooms to an expert.

**Next steps**

| # | Step | Expected output |
|---|---|---|
| 1 | Real field flights (3–10 m) | 500–1,000 real frames; synthetic + real mixed training, sim-to-real measurement |
| 2 | Domain randomization & image degradation | More robust models via light, blur and sensor-noise variety |
| 3 | Retraining with human feedback | Hard-negative dataset from "not a mushroom" decisions |
| 4 | Onboard deployment | Models moved to a drone computer (Jetson / mobile NPU) |
| 5 | Real drone integration | Mission planner connected to a MAVLink / PX4 flight controller |
| 6 | 370-species general model | ConvNeXt-Tiny species model as pipeline stage 3 |

### Getting started

**Requirements:** Godot 4.7 · Git LFS (`.blend` files and model weights) · Apple Silicon + Python 3.12/3.13 (for MLX inference) · Blender 5.3 (content generation, optional) · Android Studio (mobile app, optional)

```bash
git clone https://github.com/0xberkay/casir-ai.git
cd casir-ai
git lfs pull
```

**Running the simulation:** Open the project with Godot 4.7 (`project.godot`); main scene is `scenes/Main.tscn`. Command-line arguments:

```bash
godot --path .                       # interactive
godot --path . -- --auto-survey      # start the YOLO drone survey
godot --path . -- --aerial-survey    # start overhead at 25 m, derive the route
godot --path . -- --seed=1907 --zones=5 --rarity=Orta
godot --path . -- --benchmark        # FPS measurement -> docs/perf_results.json
godot --path . -- --capture          # preset screenshots -> previews/
```

**Tests (headless):**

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

**Python tools** (`tools/`): YOLO training (`train_mushroom_yolo.py`), MLX conversion (`convert_yolo26_mlx.py`), MLX inference (`serve_mushroom_mlx.py`, auto-started by Godot), species classifier (`train_species_mlx.py`, `species_mlx.py`), çaşır segmentation (`train_casir_mlx.py`, `serve_casir_mlx.py`), dataset verification (`verify_dataset.py`). Inference services are started and stopped by the Godot survey — no manual launching needed.

**Mobile app:**

```bash
cd android-app
./gradlew assembleDebug
./mobile_forward.sh   # USB: exposes the bridge port on the phone via adb reverse
```

### Project structure

```
scenes/      Main scene and sub-scenes (Main, Drone, Environment, DatasetStudio)
scripts/     Mission logic: autonomy/ (survey, detection), drone/, ml/, mobile/, ui/, dataset/
shaders/     Terrain, plant, water and rotor shaders
assets/      GLB models, PBR textures, terrain data, audio (incl. .import files)
blender/     Blender scenes and procedural generation scripts (scripts/)
sources/     Raw PolyHaven sources (CC0)
tools/       Python training/inference tools, texture generation
models/      Trained YOLO and MLX models + metrics (Git LFS)
tests/       Headless acceptance tests and preview scenes
android-app/ Kotlin / Jetpack Compose companion app
docs/        Licences, performance JSONs, project report (rapor/, PDF)
datasets/    Synthetic dataset outputs (not in repo, gitignored)
previews/    Generated screenshots (not in repo, gitignored)
```

### Verification and licences

Headless Godot tests cover every stage: terrain and collision acceptance, zone/scan planning, çaşır spotting coverage, the YOLO flight test, close classification and dataset occlusion. Raw measurements live in `docs/*.json` and `models/*/metrics.json`. Charts are produced by `docs/rapor/make_charts.py`, diagrams by `make_diagrams.py`. All metrics were measured on an Apple M3 (16 GB) on synthetic test sets.

For asset licences (PolyHaven CC0 and other attributions) see **[docs/ASSET_LICENSES.md](docs/ASSET_LICENSES.md)**. Full project report: **[docs/rapor/rapor.html](docs/rapor/rapor.html)** and **[docs/CASIR_AI_Proje_Raporu.pdf](docs/CASIR_AI_Proje_Raporu.pdf)**.
