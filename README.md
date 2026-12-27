# Harbor District · передача замеров памяти

Срез игры [e589591](https://github.com/corepunch/flightsim/commit/e589591ae0e8c3877c2864e79a30ac293d82c162), Smena, macOS 15 с Metal. Отдельная ветка с материалами к [задаче о бюджете](https://github.com/corepunch/flightsim/issues/203). Игру собирайте из основного репозитория. Скачайте эту ветку как ZIP и распакуйте в соседний каталог. Ветку с материалами не вливайте в main.

1. Откройте локально [отчёт](current/Harbor-assets.html). Для самопроверки запустите `python3 verify.py` из каталога материалов. Скрипт проверяет согласованность экспортированных таблиц без запуска игры.
2. Начните с [трёх контрольных запусков](current/cold-launches.csv). Строки получены из plutil в [журнале macOS](https://github.com/corepunch/flightsim/actions/runs/52013167620/job/160820043369). В [обороте камеры](current/Harbor-final-turn.csv) указан отдельный процесс с перехватом выделений. Единица в CSV с полями *_bytes — байт. В отчёте 1 МБ = 1 000 000 байт.
3. [Текстуры](current/Harbor-final-textures.csv), [модели](current/Harbor-models-by-owner.csv), [буферы по классам](current/Harbor-final-buffers.csv), [совпадения по содержимому](current/Harbor-final-buffer-owners.csv), [проверка кадров](current/Harbor-final-frame-check.csv). В буферах строка duplicate пересекается с другими строками. Суффикс small означает length < 4096. В таблице земли [137 ячеек](current/Harbor-ground-native.csv) plan_faces вычислено из плана, triangles и slot_* измерены генератором.
4. Формат вывода TRIAL — вариант, час, этап, phys_footprint, live malloc, Metal, цвет и глубина. Метрики перекрываются. У RESOURCES идут view, этап, класс, количество, запрошено, выделено. У текстур смотрите выделенные байты. Шаг view равен повороту на 90°. В PHOTODIFF считаются значения каналов, включая количество отклонений свыше 8, максимум и сумму. INDEXHITS фиксирует число попаданий и контрольную сумму граней, материалов и UV.

## Воспроизведение

Нужны macOS, Metal и зависимости сборки [Harbor CI](https://github.com/corepunch/flightsim/blob/e589591/.github/workflows/harbor-city.yml). Для нового контрольного замера возьмите актуальный main. Для точного повтора сохранённой серии выполните в репозитории игры следующие команды. В переменной EVIDENCE укажите абсолютный путь к распакованным материалам.

```bash
git worktree add --detach ../harbor-replay e589591ae0e8c3877c2864e79a30ac293d82c162
cd ../harbor-replay
make terrain-assets GAME=harbor-district
for launch in 1 2 3; do
  make -j 4 -f games/harbor-district/tests/Checks.mk first-frame-memory || exit 1
  cp build/HarborChecks/Startup/resident-stages.plist "../harbor-control-$launch.plist" || exit 1
done
git apply --check "$EVIDENCE/current/replay-e589591.patch"
git apply "$EVIDENCE/current/replay-e589591.patch"
make -j 4 -f games/harbor-district/tests/Checks.mk first-frame-memory
```

[Патч повтора](current/replay-e589591.patch) для чистого e589591 добавляет только диагностические различия. Тестовые варианты запускаются один раз на чистый каталог сборки, затем пропускаются по файлам done-*. У pooled вариант new соответствует штатному пути, base рисует те же индексы напрямую без CPU-геометрии для picking, cpu отключает объединение индексов. Не переносите диагностические переключатели, перехват Metal или чтение пикселей в поставку. Для замеров в CI см. условие [harbor-startup] в workflow и фильтр путей push. Сохраняйте итоговые таблицы до истечения срока хранения журналов.

## Происхождение данных

Каждый исходный файл `current/qa/*.patch` рассчитан на отдельный чистый [3bf800b](https://github.com/corepunch/flightsim/commit/3bf800b58f99caa3645c738ef50eee97792a8268). Применяйте один патч за раз. Файлы *-result.txt содержат выбранные строки измерений. Для heap оставлены агрегаты по классам. Варианты в разных сериях имеют разные контрольные сборки.

| Серия | Назначение |
|---|---|
| [pooled](https://github.com/corepunch/flightsim/actions/runs/52013167620) | Итог после #257 и #258, прямой рендер, CPU, попадания, дневной и ночной обороты |
| [shared](https://github.com/corepunch/flightsim/actions/runs/52012086696) | До и после переиспользования карты отражений и атласа букв |
| [indexes](https://github.com/corepunch/flightsim/actions/runs/52011054192) | Порог 1 мм, нулевой порог, радиус и прямой рендер |
| [pixels](https://github.com/corepunch/flightsim/actions/runs/52009992874) | Побайтовое сравнение текстур с совпадающими параметрами |
| [matches](https://github.com/corepunch/flightsim/actions/runs/52009216935) | Сравнение буферов по содержимому и два оборота камеры до #258 |
| [caps](https://github.com/corepunch/flightsim/actions/runs/52008127680) | Бордюры и отдельная проверка упакованных зданий |
| [objects](https://github.com/corepunch/flightsim/actions/runs/52007829562) | heap и vmmap по этапам, проба общей геометрии одежды |
| [split](https://github.com/corepunch/flightsim/actions/runs/52007711852) | Раздельные потоки нормалей и атрибутов |
| [assets](https://github.com/corepunch/flightsim/actions/runs/52007422785) | Исходный учёт геометрии, ячеек, Metal и текстур |

## Предыдущие серии

- [Старт по этапам](history/startup/README.txt) и [сравнение LOD по 1 510 домам](history/startup/Harbor-LOD-comparison.csv), включая отдельно загруженные на старте здания.
- [Разбор кадра без домов и последовательная загрузка компонентов](history/frame/README.txt).
- [Сжатие фотографий, кучи индексов, предзагрузка](history/experiments/README-ru.txt) и [номера запусков](history/experiments/runs.txt).
- [Ранние замеры, варианты и дополнительные диагностические патчи](history/more).

Исторические значения относятся к своим ревизиям и условиям. Не прибавляйте изменения разных серий. В архиве нет исходной графики, записей экрана, образов памяти или файлов сборки.
