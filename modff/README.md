# modff — наш кастом в одном зоне-файле

Весь серверный кастом живёт в `zone/english/mod.ff`, который движок грузит
штатно (последней зоной) и сам перекрывает стоковые скрипты. Никаких
`custom_scripts`, мостов и детуров скриптов — DLL только добавляет `mod`
в общий запрос загрузки зон (`ff_loader`).

## Состав (48 scriptfile-ассетов)

- `maps/mp/gametypes/war` — сток + `bots_adapter_tekno::init()` + `bots\_bot::init()`
  + ME2 (мапэдит) + AC130 на спауне игрока
- `maps/mp/gametypes/infect` — оверрайд стокового infect: сет выживших
  (AK47/xmags + FMG9 + C4 через вотчер `spawned_player`), баннер
  «^2Infect Mod» на `prematch_done`
- `maps/mp/gametypes/infectmod` — копия infect как отдельный id (резерв;
  DSR-рецепты с неизвестными именами движок отвергает, поэтому в ротации
  пока `infect_default`)
- ядро Bot Warfare с оригинальными именами: `_bot`, `_bot_internal`,
  `_bot_script`, `_bot_utility`, `_bw_stock_local`, `_tekno_spawnhelper`,
  `bots_adapter_tekno`
- вейпоинты: `_custom_map` → `bots_wp_cur` (генерик-селектор по `mapname`)
  → `wps_*` для 36 карт

## Сборка

```
python -I build_modff.py --deploy
```

Требования: `gscpack.exe` (собрать в корне репо), OAT Linker/Unlinker
(<https://github.com/Laupetin/OpenAssetTools>, путь в `OAT=`), gsc-tool
в `%TEMP%\gscpack` (ставится `build.bat` репо), дамп `tree_mp` рядом с репо.

Подкапотная механика (проверено живьём 2027-01-01):

1. компиляция: merged tree = декомпил стока (`tree_mp`) + `src/` + стаб
   `stubs/common_scripts/utility.gsc` (единственная квалифицированная ссылка —
   `exploder`); gsc-tool резолвит include'ы относительно компилируемого файла;
2. линковка: OAT Linker, проект `oat/myproj.zone` (`>game,IW5`, `>name,mod`);
3. **обязательный** фикс: OAT пишет в XFileHeader TEMP-блок 24 (без +16 на
   XAssetList) — движок молча отбрасывает такую зону; выставляем high-water 40;
4. подпись: контейнер от стокового `ui_mp.ff` с именем, пропатченным на `mod`
   (~0x141), хеши пересчитывает `gscpack rebuild`; RSA пропускается
   `-no_integrity`. Unsigned-контейнер движок не читает («Disc read error»);
5. верификация: эталонный обход (open-fastfile `walkzone`) до деплоя.
6. в `giveWeapon` имена оружия — с суффиксом `_mp` (`iw5_ak47_mp`).

Откат: убрать `mod.ff` / `TEKNO_NO_FF_LOADER=1` / вернуть `common_mp.ff.stock`.
