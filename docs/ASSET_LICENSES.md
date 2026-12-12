# Asset kaynakları ve lisanslar — ÇAŞIR-AI Faz 1

Ücretli asset kullanılmadı. Üçüncü taraf içeriğin tamamı **Poly Haven** kaynaklıdır (https://polyhaven.com). Lisansı **CC0 1.0** (kamu malı): atıf zorunlu değil, ticari kullanım serbest. İndirme betiği: `tools/fetch_polyhaven.py`. Betik resmi API'yi (`api.polyhaven.com/files/<id>`) kullanır.

## Poly Haven (CC0 1.0)
| Asset | Tür | Çözünürlük | Kullanım | Konum |
|---|---|---|---|---|
| sparse_grass | doku | 2k | arazi katmanı 0, canlı çimen | `assets/materials/textures/sparse_grass/` |
| grass_ground | doku | 2k | arazi katmanı 1, karışık bozkır | `assets/materials/textures/grass_ground/` |
| brown_mud_dry | doku | 2k | arazi katmanı 2, açık toprak | `assets/materials/textures/brown_mud_dry/` |
| rocky_trail_02 | doku | 2k | arazi katmanı 3, çakıl | `assets/materials/textures/rocky_trail_02/` |
| rock_boulder_dry | doku | 2k | arazi katmanı 4 (kaya) ve kaya modelleri | `assets/materials/textures/rock_boulder_dry/` |
| withered_grass | doku | 2k | arazi katmanı 5, saman rengi kuru çimen | `assets/materials/textures/withered_grass/` |
| grass_medium_01 | model + doku (diff, dry_diff, alpha) | 1k | çimen öbekleri | `sources/polyhaven/`, `assets/plants/grass_tufts.glb` |
| grass_medium_02 | model + doku (diff, dry_diff, alpha) | 1k | çimen öbekleri | aynı |
| dry_branches_medium_01 | model | 1k | kuru dal döküntüsü (decimate 0.2) | `assets/plants/dry_branches.glb` |
| kloofendal_48d_partly_cloudy_puresky | HDRI | 2k | gökyüzü ve ortam ışığı | `assets/materials/sky/` |

İlk denemede kullanılıp sonradan bırakılan ve silinen dokular: dry_ground_01, gravel_ground_01, rocky_terrain_02.

## Prosedürel (bu projede üretildi, kısıt yok)
- Çaşır yaprak, şemsiye çiçek/meyve ve gövde dokuları, mantar şapka/lamel/sap dokuları: `tools/make_textures.py` (numpy + Pillow, sabit seed).
- Arazi yükseklik ve yüzey haritası, çaşır bitkileri, mantarlar, kayalar: `blender/scripts/*.py`.

## Yapay zekâ ile üretilmiş görsel
Kullanılmadı. Codex ile görsel düzenleme seçeneği hazır tutuldu, ancak bu fazda gerek duyulmadı.
