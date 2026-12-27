---
title: "0 MB wolnego w MDF lub NDF – gdzie naprawdę brakuje miejsca?"
date: 2026-12-27T21:25:00+01:00
draft: true
translationKey: "sql-server-zero-free-mdf-filegroup"
slug: "sql-server-0-mb-wolnego-filegroup"
description: "Diagnostyka alarmu 0 MB wolnego w pliku danych SQL Server, mapowanie partycji i jednostek alokacji na filegroupy, błędy 1101/1105 oraz kontrolowany autogrowth."
categories: ["SQL Server"]
tags: ["SQL Server 2022","DBA","MDF","NDF","Filegroup","Autogrowth","Partycjonowanie"]
---

## Dysk ma wolne miejsce, ale plik danych wyświetla 0 MB

W jednej z analiz DBA spotkałem się z alarmem o zerowym wolnym miejscu wewnątrz pliku danych. Pierwsze pytanie brzmiało: czy SQL Server właśnie przestał mieć miejsce na zapis?

Po sprawdzeniu okazało się, że system operacyjny raportuje duży zapas fizycznej przestrzeni. Baza ma kilka grup plików, z których część została niemal całkowicie wykorzystana. Konfiguracja autogrowth przewiduje bardzo małe przyrosty.

Wcześniej opisałem [przyczyny braku autogrowth mimo włączonej opcji](/posts/autogrowth-wlaczony-plik-bazy-nie-rozszerza-sql-server/). Tutaj interesuje mnie inny problem: **w której grupie plików nastąpi następna alokacja i czy istnieje ryzyko nieudanej alokacji, nawet gdy dysk ma miejsce?**

Przykłady dotyczą SQL Server 2019/2022 na Windows. Dane, nazwy i rozmiary poniżej to fikcyjny model edukacyjny, inspirowany rzeczywistą analizą; nie ujawniam konfiguracji środowiska produkcyjnego.

## 1. Nie mylmy pliku, grupy plików i wolumenu

MDF i NDF to pliki danych, LDF służy logowi transakcyjnemu. Rozmiar fizyczny pliku nie mówi, ile jego stron jest już zajętych. Wolne miejsce wewnątrz pliku nie jest tym samym co wolna przestrzeń na wolumenie. Co więcej, wolne strony w innym filegroup nie są automatycznie dostępne dla indeksu lub partycji, która alokuje dane w konkretnej grupie.

Przykład trzech grup plików na tym samym wolumenie:

| Filegroup / plik | Rozmiar GiB | Wolne wewnątrz GiB | Autogrowth |
|---|---:|---:|---|
| PRIMARY / LabPrimary | 120 | 20 | 1 MiB |
| FG_HOT / LabHot | 200 | 0 | 64 MiB |
| FG_ARCHIVE / LabArchive | 160 | 0,1 | 100 MiB |

Na wolumenie jest 700 GiB wolnego miejsca, a LabHot ma MAXSIZE 240 GiB. W przykładzie wszystkie grupy są zapisywalne.

Jeżeli bieżące inserty trafiają do FG_HOT, 20 GiB wolnego w PRIMARY nie rozwiązuje problemu. LabHot może się jeszcze rozszerzyć, lecz jego zapas do skonfigurowanego limitu wynosi 40 GiB, a kolejne alokacje mogą być zależne od udanego autogrowth. Sam stan 0 MiB nie dowodzi jeszcze wystąpienia błędu zapisu.

## 2. Krok pierwszy: sprawdzam dokładny stan pliku

Zaczynam od ustalenia bazy i pliku zgłaszającego problem. FILEPROPERTY(name,'SpaceUsed') odczytuję w kontekście właściwej bazy, tylko dla zwykłych plików danych ROWS. Zapytania diagnostyczne są odczytowe; uruchamiam je z odpowiednią widocznością metadanych. sys.dm_os_volume_stats wymaga w SQL Server 2019 VIEW SERVER STATE, w SQL Server 2022 VIEW SERVER PERFORMANCE STATE.

```sql
-- Run in the affected user database, not in master.
USE [YourDatabase];
GO

SELECT DB_NAME() AS DatabaseName,
       df.file_id, df.name AS LogicalFile,
       fg.name AS FilegroupName, df.state_desc,
       df.size AS SizePages, u.UsedPages,
       CONVERT(bigint, df.size) - u.UsedPages AS FreePages,
       CAST(df.size / 128.0 AS decimal(19,3)) AS SizeMiB,
       CAST((CONVERT(bigint, df.size) - u.UsedPages) / 128.0
            AS decimal(19,3)) AS FreeMiB,
       df.max_size AS MaxSizePages,
       CASE
         WHEN df.max_size = -1 THEN 'UNLIMITED'
         WHEN df.max_size = 0 THEN 'NO_GROWTH'
         ELSE CONVERT(varchar(40),
                      CAST(df.max_size / 128.0 AS decimal(19,2))) + ' MiB'
       END AS ConfiguredMax,
       CASE
         WHEN df.growth = 0 THEN 'DISABLED'
         WHEN df.is_percent_growth = 1 THEN CONCAT(df.growth, '%')
         ELSE CONCAT(CAST(df.growth / 128.0 AS decimal(19,2)), ' MiB')
       END AS GrowthSetting,
       vs.volume_id, vs.volume_mount_point,
       CAST(vs.available_bytes / 1073741824.0 AS decimal(19,2)) AS VolumeFreeGiB
FROM sys.database_files AS df
JOIN sys.filegroups AS fg ON fg.data_space_id = df.data_space_id
CROSS APPLY (VALUES (CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed'))))
    AS u(UsedPages)
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), df.file_id) AS vs
WHERE df.type = 0
ORDER BY fg.name, df.file_id;
```

Jedna strona ma 8 KiB; 128 stron to 1 MiB. Kolumna FreePages pozwala odróżnić faktyczne zero od zera wynikającego z zaokrąglenia w panelu monitoringu. NULL nie oznacza zera: oznacza brak podstaw do interpretacji danego pomiaru. Wolne strony nie są też wolnymi bajtami wewnątrz już zaalokowanych stron.

VolumeFreeGiB opisuje cały wolumen, a nie rezerwę tylko dla konkretnego pliku. Gdy kilka plików ma ten sam volume_id, nie dodaję tej wartości wielokrotnie. MAXSIZE=-1 nie oznacza nieskończonego wzrostu: istnieją limity silnika i storage.

## 3. Krok drugi: która grupa rzeczywiście ma problem?

Wynik jednego pliku nie wystarczy do oceny całej grupy.

```sql
-- ROWS filegroup summary; unknown measurements remain NULL.
;WITH F AS
(
    SELECT df.data_space_id, df.state, df.is_read_only,
           df.size AS SizePages,
           CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed')) AS UsedPages
    FROM sys.database_files AS df
    WHERE df.type = 0
)
SELECT fg.name AS FilegroupName, fg.is_default,
       fg.is_read_only, fg.is_autogrow_all_files,
       COUNT(*) AS DataFileCount,
       SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0 THEN 1 ELSE 0 END)
           AS OnlineWritableFiles,
       CAST(SUM(CONVERT(bigint, F.SizePages))/128.0 AS decimal(19,3)) AS SizeMiB,
       CASE WHEN COUNT(F.UsedPages) = COUNT(*)
            THEN CAST(SUM(CONVERT(bigint,F.SizePages)-F.UsedPages)/128.0
                 AS decimal(19,3)) END AS FreeMiB,
       SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                AND F.UsedPages IS NULL THEN 1 ELSE 0 END) AS UnknownWritableFiles,
       CASE WHEN SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                               AND F.UsedPages IS NULL THEN 1 ELSE 0 END) = 0
                  AND fg.is_read_only = 0
            THEN CAST(SUM(CASE WHEN F.state = 0 AND F.is_read_only = 0
                               THEN CONVERT(bigint,F.SizePages)-F.UsedPages
                               ELSE 0 END)/128.0 AS decimal(19,3))
       END AS OnlineWritableFreeMiB
FROM F
JOIN sys.filegroups AS fg ON fg.data_space_id = F.data_space_id
GROUP BY fg.name, fg.is_default, fg.is_read_only, fg.is_autogrow_all_files
ORDER BY fg.name;
```

FreeMiB to suma wolnych stron we wszystkich zwykłych plikach danych danej grupy, OnlineWritableFreeMiB zawęża obraz do plików online i zapisywalnej grupy. Jeśli któryś istotny pomiar jest nieznany, nie przypisuję mu zera. Brak plików online i zapisywalnych jest osobnym stanem do wyjaśnienia.

Jeżeli w tej samej grupie istnieją inne pliki zdolne do przyjęcia alokacji, pełny pojedynczy NDF nie musi oznaczać pełnego filegroup. Proportional fill rozdziela alokacje z uwagi na wolną przestrzeń wewnątrz plików tej grupy. Nie przenosi jednak alokacji do obcej grupy plików. is_autogrow_all_files pokazuje, czy skonfigurowano wzrost wszystkich plików grupy naraz, co ma znaczenie dla wymaganego miejsca na wolumenach.

Nie zakładam też, że grupa o nazwie FG_ARCHIVE jest tylko do odczytu. Decyduje jej rzeczywisty stan oraz sposób, w jaki aplikacja korzysta z danych archiwalnych.

## 4. Krok trzeci: do której grupy trafia partycja?

Dla niepartycjonowanego rowstore data_space_id wskazuje grupę plików. Dla partycjonowanego indeksu wskazuje schemat partycjonowania. Dlatego zwykły JOIN sys.indexes → sys.filegroups może pominąć partycjonowane obiekty.

Poniższe zapytanie mapuje indeksy rowstore i sterty na grupy docelowe ich partycji. Pokazuje również funkcję i granice zakresów.

```sql
-- Logical rowstore partition destination (heap or B-tree).
SELECT s.name AS SchemaName, t.name AS TableName,
       COALESCE(i.name, N'(heap)') AS IndexName,
       p.partition_number, ds.name AS IndexDataSpace,
       sch.name AS PartitionScheme,
       pf.name AS PartitionFunction,
       pf.boundary_value_on_right AS IsRangeRight,
       lo.value AS LowerBoundary,
       hi.value AS UpperBoundary,
       fg.name AS RowstoreFilegroup
FROM sys.tables AS t
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.indexes AS i ON i.object_id = t.object_id
JOIN sys.partitions AS p
  ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.partition_schemes AS sch ON sch.data_space_id = i.data_space_id
LEFT JOIN sys.partition_functions AS pf ON pf.function_id = sch.function_id
LEFT JOIN sys.destination_data_spaces AS dds
  ON dds.partition_scheme_id = sch.data_space_id
 AND dds.destination_id = p.partition_number
LEFT JOIN sys.filegroups AS fg
  ON fg.data_space_id = COALESCE(dds.data_space_id, i.data_space_id)
LEFT JOIN sys.partition_range_values AS lo
  ON lo.function_id = pf.function_id AND lo.boundary_id = p.partition_number - 1
LEFT JOIN sys.partition_range_values AS hi
  ON hi.function_id = pf.function_id AND hi.boundary_id = p.partition_number
WHERE t.is_ms_shipped = 0 AND i.type IN (0,1,2)
  AND i.is_disabled = 0 AND i.is_hypothetical = 0
ORDER BY s.name, t.name, i.index_id, p.partition_number;
```

Dla RANGE RIGHT dolna granica jest w danej partycji (górna należy już do kolejnej), dla RANGE LEFT odwrotnie. Należy uwzględnić skrajne partycje i ewentualne rzeczywiste wartości NULL w funkcji. Na podstawie wartości klucza partycjonującego i faktycznych granic ustalam, dokąd ma trafić zapis. Każdy indeks może mieć inne rozmieszczenie.

### Rzeczywista alokacja, a nie tylko plan rozmieszczenia

Sam schemat partycjonowania nie odpowiada w pełni na pytanie o zajętość. Dane LOB mogą mieć odrębne rozmieszczenie. Dlatego dla wskazanej grupy sprawdzam faktyczne jednostki alokacji, korzystając z sys.allocation_units.data_space_id. Zmieniam parametr @Filegroup na nazwę z alarmu.

```sql
-- Actual rowstore allocations aggregated by allocation-unit filegroup.
DECLARE @Filegroup sysname = N'FG_HOT'; -- Replace with the alerted filegroup.
IF NOT EXISTS (SELECT 1 FROM sys.filegroups WHERE name = @Filegroup)
    THROW 51001, 'Filegroup not found in current database.', 1;

SELECT TOP (50) fg.name AS AllocationFilegroup,
       s.name AS SchemaName, t.name AS TableName,
       COALESCE(i.name, N'(heap)') AS IndexName,
       p.partition_number, au.type_desc AS AllocationType,
       CAST(SUM(au.total_pages)/128.0 AS decimal(19,2)) AS ReservedMiB,
       CAST(SUM(au.used_pages)/128.0 AS decimal(19,2)) AS UsedMiB
FROM sys.allocation_units AS au
JOIN sys.partitions AS p
  ON (au.type IN (1,3) AND au.container_id = p.hobt_id)
  OR (au.type = 2 AND au.container_id = p.partition_id)
JOIN sys.indexes AS i
  ON p.object_id = i.object_id AND p.index_id = i.index_id
JOIN sys.tables AS t ON t.object_id = p.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.filegroups AS fg ON fg.data_space_id = au.data_space_id
WHERE fg.name = @Filegroup
  AND t.is_ms_shipped = 0 AND i.type IN (0,1,2)
  AND au.type IN (1,2,3) AND i.is_hypothetical = 0
GROUP BY fg.name, s.name, t.name, i.name, p.partition_number, au.type_desc
ORDER BY SUM(au.total_pages) DESC;
```

Łączenie po hobt_id dotyczy IN_ROW_DATA i ROW_OVERFLOW_DATA, po partition_id LOB_DATA. Otrzymuję listę największych alokacji rowstore w wybranej grupie, nie rozkład stron między konkretnymi plikami. Zapytanie nie obejmuje columnstore, FILESTREAM i wszystkich wewnętrznych obiektów silnika. Zsumowane wyniki nie muszą więc odpowiadać całemu zajętemu miejscu w filegroup. Po dużych operacjach DDL także odroczone dealokacje mogą wpłynąć na obraz.

## 5. Krok czwarty: alarm czy faktyczny błąd?

| Objaw | Interpretacja |
|---|---|
| FreePages = 0, ale plik może rosnąć | Należy ocenić ryzyko i szybkość autogrowth; nie jest to dowód awarii |
| Filegroup nie ma przestrzeni dla wymaganej alokacji | Zapis/operacja może się nie powieść |
| 1101 lub 1105 | Nieudana alokacja strony lub miejsca w konkretnej grupie; czytam treść błędu |
| 9002 | Problem z logiem transakcyjnym; inna diagnostyka |

Sprawdzam dziennik SQL Server, log aplikacji i przedział czasu alarmu. W razie potrzeby powtarzam odczyt dla archiwów ERRORLOG, zmieniając pierwszy argument sp_readerrorlog. Szukam także zdarzeń wzrostu plików w monitoringu lub Extended Events. Brak wpisu w aktualnym ERRORLOG nie jest dowodem braku problemu.

```sql
-- Error log searches, current SQL Server log only.
EXEC master.sys.sp_readerrorlog 0, 1, N'Error: 1101';
EXEC master.sys.sp_readerrorlog 0, 1, N'Error: 1105';
EXEC master.sys.sp_readerrorlog 0, 1, N'Autogrow';

-- Transaction log is a different problem.
SELECT d.recovery_model_desc, d.log_reuse_wait_desc,
       CAST(l.total_log_size_in_bytes/1048576.0 AS decimal(19,2)) AS LogSizeMiB,
       CAST(l.used_log_space_in_bytes/1048576.0 AS decimal(19,2)) AS LogUsedMiB,
       l.used_log_space_in_percent
FROM sys.databases AS d
CROSS JOIN sys.dm_db_log_space_usage AS l
WHERE d.database_id = DB_ID();
```

Dostęp do logu błędów wymaga odpowiednich uprawnień, w SQL Server 2022 VIEW ANY ERROR LOG. W przypadku logu analizuję log_reuse_wait_desc i aktywne transakcje, zamiast stosować FILEPROPERTY dla LDF.

## 6. Krok piąty: usuwam niebezpieczną zależność od autogrowth

Jeżeli docelowa grupa jest zapisywalna, storage i MAXSIZE pozwalają na kontrolowane powiększenie, a zatwierdzony plan pojemności przewiduje tę przestrzeń, rozważam zwiększenie pliku z wyprzedzeniem. Nie chcę, aby rutynowy zapis każdorazowo wymuszał rozszerzenie pliku w krytycznej ścieżce aplikacji.

W fikcyjnym modelu powiększenie LabHot z 200 do 210 GiB pozostaje poniżej 240 GiB MAXSIZE. Przyrost 1 GiB jest jedynie przykładem do testów, nie uniwersalną rekomendacją. Poniższe polecenie jest celowo zakomentowane, aby skrypt diagnostyczny niczego nie zmienił:

```sql
/*
 FICTIONAL LAB EXAMPLE ONLY - no change is executed.
 Current LabHot: 200 GiB, configured MAXSIZE: 240 GiB.
 Planned size: 210 GiB = 215040 MiB. Growth: 1 GiB.
 Recheck all limits, volumes, backup and maintenance approval first.

ALTER DATABASE [LabCapacity]
MODIFY FILE
(
    NAME = N'LabHot',
    SIZE = 215040MB,
    FILEGROWTH = 1024MB
);
*/
```

SIZE to **nowy całkowity rozmiar**, nie dodatkowy przyrost. FILEGROWTH to dopiero wielkość kolejnego automatycznego rozszerzenia. SQL Server używa jednostki MB równoważnej MiB w tych obliczeniach. Zmiana MAXSIZE, dodanie pliku do docelowego filegroup czy rozszerzenie storage wymagają osobnego zatwierdzenia.

Mały wzrost, np. 1 MiB dla dużego, stale rosnącego pliku, może generować wiele operacji i podnosić opóźnienia. Zbyt duży może z kolei trwać nadmiernie długo lub nie zmieścić się w dostępnej przestrzeni. Dobieram wielkość na podstawie tempa wzrostu, pomiarów czasu autogrowth i rezerwy. Instant File Initialization może pomóc przy wzroście plików danych, ale np. TDE uniemożliwia tę optymalizację dla plików danych; log ma odrębne zasady (SQL Server 2022 obsługuje IFI dla autogrowth logu do 64 MB). Nie zakładam, że wystarczy samo IFI.

Nie wykonuję SHRINK jako reakcji na zero wolnych stron. Zmniejszanie pliku nie tworzy nowej wolnej przestrzeni w filegroup. Nie usuwam plików MDF/NDF/LDF z dysku ani nie zmieniam archiwalnej grupy na READ_ONLY bez sprawdzenia zależności.

## 7. Jak powinien wyglądać sensowny alarm?

Dla każdej zapisywalnej grupy plików monitoruję osobno:

- wolne strony i tempo ich ubywania,
- możliwość wzrostu przy aktualnym MAXSIZE i FILEGROWTH, stan plików oraz ustawienia wzrostu grupowego,
- wolną przestrzeń każdego rzeczywistego wolumenu, czas i liczbę zdarzeń autogrowth,
- błędy 1101/1105 i ewentualny wpływ na aplikację,
- szacowany czas do wyczerpania pojemności na podstawie obserwowanego tempa wzrostu.

Jeśli nowe dane napływają do FG_HOT, a FG_ARCHIVE ma być statyczna, różnicuję progi alarmów. Nie wyciszam jednak w ciemno alarmów o archiwum: najpierw sprawdzam, czy opóźnione inserty, zadania lub inne indeksy nadal alokują tam strony.

## Podsumowanie

Alarm „0 MB free space” powinien uruchomić diagnostykę, nie automatyczny SHRINK ani zmianę wszystkich plików. Sprawdzam dokładny stan stron, właściwy filegroup, rzeczywiste alokacje i możliwość wzrostu. To naturalne uzupełnienie planowania REBUILD: najpierw rozumiem przyczynę alarmu, potem oceniam budżet większych operacji.

**Wolne miejsce na dysku nie jest równoznaczne z miejscem dostępnym dla następnego zapisu w SQL Server.**

## Dokumentacja Microsoft

- [MSSQLSERVER_1101](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-1101-database-engine-error)
- [MSSQLSERVER_1105](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-1105-database-engine-error?view=sql-server-ver16)
- [FILEPROPERTY](https://learn.microsoft.com/en-us/sql/t-sql/functions/fileproperty-transact-sql?view=sql-server-ver16)
- [sys.database_files](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-files-transact-sql)
- [sys.dm_os_volume_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-os-volume-stats-transact-sql)
- [Database files and filegroups](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-files-and-filegroups)
- [sys.allocation_units](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-allocation-units-transact-sql?view=sql-server-ver16)
- [Configure autogrow and autoshrink](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/database-file-operations/considerations-autogrow-autoshrink)
- [Instant file initialization](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-instant-file-initialization?view=sql-server-ver16)
- [sp_readerrorlog](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-readerrorlog-transact-sql?view=sql-server-ver16)
