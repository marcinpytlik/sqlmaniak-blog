---
title: "Czy stać nas na REBUILD? Konserwacja indeksów w wieloterabajtowej bazie SQL Server"
date: 2026-12-27T21:07:00+01:00
draft: true
translationKey: "sql-server-index-rebuild-capacity"
slug: "sql-server-rebuild-indeksow-ryzyko"
description: "Studium przypadku DBA: jak ocenić rzeczywistą przestrzeń w filegroup, limity MAXSIZE, log transakcyjny i potrzebę przebudowy indeksu przed maintenance."
categories: ["SQL Server"]
tags: ["SQL Server 2022","DBA","Indeksy","REBUILD","Storage","Wydajność","VLDB"]
---

## Czy możemy przebudować indeksy?

W dużym środowisku SQL Server spotkałem się z pytaniem, które na pierwszy rzut oka wydaje się proste: czy możemy uruchomić przebudowę indeksów w bazie mającej wiele terabajtów?

Mamy kilka plików danych należących do jednej grupy plików. Niektóre mają bardzo mało wolnego miejsca, inne mogą się jeszcze powiększać. Wolne miejsce na wolumenie jest większe od dopuszczalnego wzrostu pliku. Największe indeksy liczą terabajty.

Nie zaczynam od ALTER INDEX. Zaczynam od bilansu przestrzeni.

Poniższy przykład jest inspirowany rzeczywistą analizą DBA. Nazwy, układ i liczby zostały zastąpione **fikcyjnym modelem dydaktycznym**. Nie przedstawiam wyników produkcyjnych ani pomiarów przeprowadzonego REBUILD. Koncentruję się na rowstore w SQL Server 2019/2022 na Windows.

## 1. Trzy różne znaczenia wolnego miejsca

| Wielkość | Znaczenie |
|---|---|
| Wolne strony wewnątrz pliku danych | Miejsce już przydzielone do pliku, dostępne dla nowej alokacji |
| Wolne miejsce na wolumenie | Miejsce widoczne w systemie operacyjnym, współdzielone przez wszystkie znajdujące się tam pliki |
| Dopuszczalny wzrost pliku | Pozostała przestrzeń do MAXSIZE, z uwzględnieniem autogrowth i limitu silnika |

Te trzy wartości nie są zamienne. SQL Server nie wykorzysta automatycznie całej rezerwy wolumenu, jeśli plik ma osiągnięty MAXSIZE albo FILEGROWTH jest wyłączony. MAXSIZE=UNLIMITED także nie znosi fizycznych i silnikowych ograniczeń.

Ponadto wolne strony w innym filegroup nie stanowią automatycznie przestrzeni dla przebudowy danego indeksu.

## 2. Studium przypadku: 9000 GiB plików danych

W modelu mamy cztery pliki w tej samej grupie PRIMARY. Wszystkie wartości wyrażam w GiB (1 GiB = 2³⁰ bajtów). Poniższe liczby są celowo zmienione względem rzeczywistego przypadku.

| Plik | Wolumen | Rozmiar GiB | Wolne wewnątrz GiB | Wzrost do limitu GiB |
|---|---|---:|---:|---:|
| A1 | A | 3500 | 0 | 20 |
| A2 | A | 2500 | 100 | 30 |
| B1 | B | 2000 | 100 | 100 |
| B2 | B | 1000 | 200 | UNLIMITED |
| Razem | | 9000 | 400 | |

Wolumen A ma 600 GiB wolnego miejsca, wolumen B 500 GiB. Przyjmijmy przykładową rezerwę operacyjną 100 GiB na każdym wolumenie i załóżmy, że wszystkie pliki mają aktywny wzrost.

| Wolumen | Wolne fizycznie | Po odjęciu rezerwy | Teoretyczny wzrost grupy |
|---|---:|---:|---:|
| A | 600 | 500 | min(500, 20 + 30) = 50 |
| B | 500 | 400 | 400 (ograniczenie fizyczne) |
| Razem | 1100 | 900 | 450 |

Łączny orientacyjny pułap alokacji w tej grupie plików to **400 + 450 = 850 GiB**. Nie jest to zarezerwowana przestrzeń, lecz statyczny pułap przy przyjętych założeniach. Nie uwzględnia dodatkowego marginesu wewnątrz filegroup, równoległych operacji, rozmiaru kroków autogrowth, limitów storage czy ustawienia AUTOGROW_ALL_FILES. Jeśli LOG lub tempdb mają wspólny wolumen z plikami danych, konkurują o tę samą rezerwę. Nie wolno dodawać 600 GiB osobno dla A1 i A2.

## 3. Proportional fill: gdzie trafią nowe strony?

SQL Server rozdziela alokacje między pliki w ramach danej grupy proporcjonalnie do dostępnej przestrzeni. Dodatkowy plik z dużym zapasem może obsłużyć większą część nowych alokacji. Mechanizm nie oznacza równego rozkładu I/O ani automatycznego przenoszenia wszystkich istniejących danych.

W modelu dwa pierwsze pliki mają ograniczony wzrost, a ostatni może powiększać się do ograniczeń systemu. Duża przebudowa może zatem mocno obciążyć jeden wolumen. Przed zmianą MAXSIZE lub dodaniem pliku sprawdzam zasady storage, realną przepustowość, opóźnienia i plan pojemności. Samo ustawienie UNLIMITED nie jest planem.

## 4. Dlaczego REBUILD wymaga przestrzeni?

Przy przebudowie tworzona jest nowa struktura, podczas gdy stara nadal zajmuje przestrzeń do momentu zakończenia odpowiedniej fazy operacji; duże dealokacje mogą być odroczone po COMMIT. W zależności od trybu dochodzi też workspace sortowania, tymczasowy indeks mapujący dla części operacji online i koszty wersjonowania wierszy. Online nie oznacza bezkosztowo ani bez blokad.

SORT_IN_TEMPDB=ON może przenieść pośrednie sortowanie do tempdb, ale nie przenosi tam docelowej struktury indeksu. Jeżeli sortowanie nie jest potrzebne, parametr może nie mieć znaczenia. Trzeba przewidzieć także przestrzeń dla logu tempdb i bazy użytkownika.

Rozmiar nowego indeksu zależy m.in. od FILLFACTOR, kompresji, typu i rozkładu danych oraz LOB. UsedGiB nie jest dokładnym kosztem dodatkowej alokacji. To sygnał do kwalifikacji, nie gwarancja.

Przykładowe indeksy (fikcyjne):

| Indeks | Aktualne UsedGiB | Wstępna decyzja przy 850 GiB pułapu |
|---|---:|---|
| IX_A (clustered) | 4500 | Wstrzymać pełny REBUILD |
| IX_B (clustered) | 1500 | Wstrzymać pełny REBUILD |
| IX_C (nonclustered) | 700 | Za mały margines; odroczyć i zmierzyć |
| IX_D (nonclustered) | 200 | Kandydat do dalszej analizy, nie automatyczna zgoda |

W decyzji zakładam roboczo porównywalną wielkość przebudowywanej struktury. Nie wiem jeszcze, ile wynosi udział IN_ROW_DATA, LOB_DATA i ROW_OVERFLOW_DATA, więc nie wyciągam z tabeli precyzyjnego wniosku o dodatkowych GiB.

## 5. Skrypt diagnostyczny: najpierw metadane

Poniższe bloki uruchamiam kolejno w jednej dedykowanej sesji SSMS, po wskazaniu właściwej bazy. Są również dostępne w jednym pliku SQL. Nie wykonują ALTER INDEX, zmian plików ani DML na obiektach użytkownika. Tworzą tylko lokalne tabele tymczasowe. Wymagają odpowiednich uprawnień diagnostycznych; m.in. dla sys.dm_os_volume_stats VIEW SERVER STATE w 2019 lub VIEW SERVER PERFORMANCE STATE w 2022, a dla sys.dm_db_partition_stats w 2022 VIEW DATABASE PERFORMANCE STATE i VIEW SECURITY DEFINITION. Nie uruchamiam ich w ograniczonym kontekście bez weryfikacji kompletności wyników.

### 5.1. Pliki, filegroups i wolumeny

```sql
-- Run in a new SSMS session; replace the database name.
USE [YourDatabase];
GO
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#RebuildFiles') IS NOT NULL
    DROP TABLE #RebuildFiles;

SELECT df.file_id, fg.name AS FilegroupName,
       df.name AS LogicalFile,
       df.state_desc, fg.is_read_only, fg.is_autogrow_all_files,
       df.is_read_only AS FileReadOnly,
       CONVERT(bigint, df.size) AS SizePages,
       CONVERT(bigint, FILEPROPERTY(df.name, 'SpaceUsed')) AS UsedPages,
       df.max_size AS MaxSizePages,
       df.growth AS GrowthSetting,
       df.is_percent_growth,
       NULLIF(vs.volume_id, N'') AS VolumeId,
       vs.volume_mount_point,
       vs.available_bytes AS VolumeFreeBytes
INTO #RebuildFiles
FROM sys.database_files AS df
JOIN sys.filegroups AS fg ON fg.data_space_id = df.data_space_id
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), df.file_id) AS vs
WHERE df.type = 0;

SELECT file_id, FilegroupName, LogicalFile, state_desc,
       is_read_only, FileReadOnly, is_autogrow_all_files,
       CAST(SizePages / 131072.0 AS decimal(19,2)) AS SizeGiB,
       CAST(UsedPages / 131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST((SizePages-UsedPages) / 131072.0 AS decimal(19,2)) AS FreeGiB,
       MaxSizePages, GrowthSetting, is_percent_growth,
       VolumeId, volume_mount_point,
       CAST(VolumeFreeBytes / 1073741824.0 AS decimal(19,2)) AS VolumeFreeGiB
FROM #RebuildFiles
ORDER BY FilegroupName, file_id;
```

Rozmiary plików są wyrażone w stronach 8 KiB. 131072 stron to 1 GiB. MaxSizePages=-1 oznacza wzrost do ograniczeń silnika i storage, 0 oznacza brak dalszego wzrostu; GrowthSetting=0 blokuje autogrowth. W przypadku procentowego wzrostu krok nie jest stały.

### 5.2. Budżet wzrostu wybranej grupy

```sql
-- Screening budget for ONE target filegroup, not the entire database.
DECLARE @TargetFilegroup sysname = N'PRIMARY';
DECLARE @ReserveGiB decimal(19,2) = 100.0;

IF NOT EXISTS (SELECT 1 FROM #RebuildFiles WHERE FilegroupName = @TargetFilegroup)
    THROW 51001, 'Target filegroup not found.', 1;

;WITH F AS
(
    SELECT VolumeId, volume_mount_point, VolumeFreeBytes,
           (SizePages - UsedPages) / 131072.0 AS InternalFreeGiB,
           CASE
             WHEN GrowthSetting = 0 OR MaxSizePages = 0 THEN 0
             WHEN MaxSizePages = -1 AND SizePages < 2147483647
                THEN (2147483647 - SizePages) / 131072.0
             WHEN MaxSizePages > SizePages
                THEN (CONVERT(bigint, MaxSizePages) - SizePages) / 131072.0
             ELSE 0
           END AS FileGrowthLimitGiB
    FROM #RebuildFiles
    WHERE FilegroupName = @TargetFilegroup
      AND state_desc = 'ONLINE' AND is_read_only = 0 AND FileReadOnly = 0
),
V AS
(
    SELECT VolumeId, MIN(volume_mount_point) AS ExampleMountPoint,
           CASE WHEN COUNT(InternalFreeGiB) = COUNT(*)
                THEN SUM(InternalFreeGiB) END AS InternalFreeGiB,
           SUM(FileGrowthLimitGiB) AS FileGrowthLimitGiB,
           CASE WHEN VolumeId IS NOT NULL
                     AND COUNT(VolumeFreeBytes) = COUNT(*)
                THEN MIN(VolumeFreeBytes) / 1073741824.0 END AS PhysicalFreeGiB
    FROM F
    GROUP BY VolumeId
)
SELECT VolumeId, ExampleMountPoint,
       CAST(InternalFreeGiB AS decimal(19,2)) AS InternalFreeGiB,
       CAST(FileGrowthLimitGiB AS decimal(19,2)) AS FileGrowthLimitGiB,
       CAST(PhysicalFreeGiB AS decimal(19,2)) AS PhysicalFreeGiB,
       CAST(CASE WHEN PhysicalFreeGiB IS NULL THEN NULL
                 WHEN PhysicalFreeGiB <= @ReserveGiB THEN 0
                 WHEN PhysicalFreeGiB - @ReserveGiB < FileGrowthLimitGiB
                   THEN PhysicalFreeGiB - @ReserveGiB
                 ELSE FileGrowthLimitGiB END AS decimal(19,2)) AS GrowthCeilingGiB
FROM V
ORDER BY ExampleMountPoint;
```

GrowthCeilingGiB to mniejsza z wartości: sumarycznego potencjału wzrostu plików danej grupy na danym wolumenie albo wolnej przestrzeni wolumenu po odjęciu ustalonej rezerwy. Wartość NULL oznacza, że nie ma podstaw do obliczenia bezpiecznego pułapu. Skrypt grupuje po identyfikatorze wolumenu, nie po literze dysku. Wiersz bez identyfikatora wolumenu wymaga dodatkowej weryfikacji, nie jest traktowany jako jeden znany dysk. Suma nadal może przeszacować dostępny wzrost np. przy krokach autogrowth, współdzielonym thin-provisioned storage lub AUTOGROW_ALL_FILES. Rezerwę należy ustalić indywidualnie.

### 5.3. Rozmiary i alokacje największych indeksów

```sql
-- Largest enabled rowstore indexes and their allocation types/partitions.
IF OBJECT_ID('tempdb..#RebuildIndexParts') IS NOT NULL
    DROP TABLE #RebuildIndexParts;

SELECT s.name AS SchemaName, t.name AS TableName, i.name AS IndexName,
       i.object_id, i.index_id, i.type_desc, i.fill_factor,
       ps.partition_number, ps.row_count, ds.name AS IndexDataSpace,
       fg.name AS RowstoreFilegroup, lobds.name AS TableLobDataSpace,
       ps.in_row_used_page_count AS InRowPages,
       ps.lob_used_page_count AS LobPages,
       ps.row_overflow_used_page_count AS OverflowPages,
       ps.used_page_count AS UsedPages,
       ps.reserved_page_count AS ReservedPages
INTO #RebuildIndexParts
FROM sys.dm_db_partition_stats AS ps
JOIN sys.indexes AS i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
JOIN sys.tables AS t ON t.object_id = i.object_id
JOIN sys.schemas AS s ON s.schema_id = t.schema_id
JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
LEFT JOIN sys.destination_data_spaces AS dds
  ON dds.partition_scheme_id = i.data_space_id
 AND dds.destination_id = ps.partition_number
LEFT JOIN sys.filegroups AS fg
  ON fg.data_space_id = COALESCE(dds.data_space_id, i.data_space_id)
LEFT JOIN sys.data_spaces AS lobds ON lobds.data_space_id = t.lob_data_space_id
WHERE i.type IN (1,2) AND i.is_disabled = 0
  AND i.is_hypothetical = 0 AND t.is_ms_shipped = 0;

SELECT TOP (30) SchemaName, TableName, IndexName, type_desc,
       COUNT(*) AS Partitions,
       CAST(SUM(InRowPages)/131072.0 AS decimal(19,2)) AS InRowGiB,
       CAST(SUM(LobPages)/131072.0 AS decimal(19,2)) AS LobGiB,
       CAST(SUM(OverflowPages)/131072.0 AS decimal(19,2)) AS OverflowGiB,
       CAST(SUM(UsedPages)/131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST(SUM(ReservedPages)/131072.0 AS decimal(19,2)) AS ReservedGiB
FROM #RebuildIndexParts
GROUP BY SchemaName, TableName, IndexName, type_desc
ORDER BY SUM(UsedPages) DESC;

SELECT TOP (50) SchemaName, TableName, IndexName, partition_number,
       IndexDataSpace, RowstoreFilegroup, TableLobDataSpace, fill_factor,
       CAST(InRowPages/131072.0 AS decimal(19,2)) AS InRowGiB,
       CAST(LobPages/131072.0 AS decimal(19,2)) AS LobGiB,
       CAST(OverflowPages/131072.0 AS decimal(19,2)) AS OverflowGiB,
       CAST(UsedPages/131072.0 AS decimal(19,2)) AS UsedGiB,
       CAST(ReservedPages/131072.0 AS decimal(19,2)) AS ReservedGiB
FROM #RebuildIndexParts
ORDER BY UsedPages DESC;
```

Liczby z DMV są przybliżonym stanem metadanych. Used i Reserved odpowiadają różnym pojęciom; rozbijam IN_ROW, LOB i OVERFLOW. Rozkład na partycje pozwala ocenić, czy zamiast całego indeksu można przebudować jedną istniejącą partycję. RowstoreFilegroup pokazuje docelowe miejsce indeksu/partycji; LOB może mieć odrębne rozmieszczenie, które wymaga dodatkowej weryfikacji. Nie sumuję UsedGiB dla całej tabeli i indeksu klastrowanego jako dwóch oddzielnych kopii danych.

## 6. LOG i tempdb to odrębny budżet

Niskie bieżące wykorzystanie logu, nawet w SIMPLE, nie oznacza, że dużą operację można wykonać w aktualnie przydzielonym logu. Aktywna transakcja może uniemożliwić ponowne wykorzystanie logu, a online REBUILD zwiększa nakład pracy podczas współbieżnego DML. FULL i regularny backup LOG nie gwarantują możliwości obcięcia aktywnej części logu. Nie zmieniam recovery model tylko na potrzeby maintenance bez zatwierdzonego planu odzyskiwania.

Sprawdzam rozmiar i zajętość logu, jego ograniczenia oraz przyczynę braku ponownego użycia. Sprawdzam też, czy istnieje wstrzymana operacja RESUMABLE:

```sql
-- Transaction log and resumable operations in the target database.
SELECT name, recovery_model_desc, log_reuse_wait_desc,
       is_accelerated_database_recovery_on
FROM sys.databases WHERE database_id = DB_ID();

SELECT CAST(total_log_size_in_bytes/1073741824.0 AS decimal(19,2)) AS LogSizeGiB,
       CAST(used_log_space_in_bytes/1073741824.0 AS decimal(19,2)) AS LogUsedGiB,
       used_log_space_in_percent
FROM sys.dm_db_log_space_usage;

SELECT total_vlf_count, active_vlf_count, log_truncation_holdup_reason
FROM sys.dm_db_log_stats(DB_ID());

SELECT f.name, f.size/131072.0 AS LogFileGiB,
       f.max_size AS MaxSizePages, f.growth, f.is_percent_growth,
       v.volume_id, v.volume_mount_point,
       v.available_bytes/1073741824.0 AS VolumeFreeGiB
FROM sys.database_files AS f
OUTER APPLY sys.dm_os_volume_stats(DB_ID(), f.file_id) AS v
WHERE f.type = 1;

SELECT OBJECT_SCHEMA_NAME(object_id) AS SchemaName,
       OBJECT_NAME(object_id) AS TableName, name AS IndexName,
       partition_number, state_desc, percent_complete, page_count
FROM sys.index_resumable_operations;
```

Nie sumuję VolumeFreeGiB dla plików współdzielących wolumen. Oddzielnie przechodzę do tempdb i oceniam rozmiar i wolne miejsce w plikach danych (sys.dm_db_file_space_usage), log (sys.dm_db_log_space_usage) oraz wolną przestrzeń na wolumenach. Jeżeli ADR jest aktywne, sprawdzam także koszty Persistent Version Store w bazie użytkownika. Przy AG i replikacji plan musi uwzględnić kolejki transportu i redo oraz opóźnienie replikacji.

## 7. Dopiero teraz sprawdzam fragmentację i gęstość stron

Czy wysoki procent fragmentacji uzasadnia koszt REBUILD? Nie sam w sobie. Potrzebuję dowodu, że stan indeksu wpływa na rzeczywiste zapytania. Porównuję z Query Store czasy, CPU, logical reads, plany oraz liczbę wykonań. Małe, nieużywane lub skanowane rzadko indeksy nie zawsze wymagają reorganizacji. Aktualizacja statystyk może być trafniejsza, jeśli problemem są błędne estymacje liczności.

Opcjonalny pomiar pozostawiam wyłączony domyślnie. Włączam tylko dla wskazanego, sprawdzonego indeksu i partycji:

```sql
-- Optional physical statistics: OFF by default.
DECLARE @RunPhysicalStats bit = 0;
DECLARE @TargetSchema sysname = N'dbo';
DECLARE @TargetTable sysname = NULL;
DECLARE @TargetIndex sysname = NULL;
DECLARE @PartitionNumber int = 1;
DECLARE @Mode varchar(8) = 'LIMITED';

IF @RunPhysicalStats = 1
BEGIN
    IF @Mode NOT IN ('LIMITED','SAMPLED')
        THROW 51002, 'Use LIMITED or SAMPLED only.', 1;
    DECLARE @ObjectId int = OBJECT_ID(QUOTENAME(@TargetSchema) + N'.'
                                      + QUOTENAME(@TargetTable), 'U');
    DECLARE @IndexId int = (SELECT index_id FROM sys.indexes
        WHERE object_id = @ObjectId AND name = @TargetIndex
          AND type IN (1,2) AND is_disabled = 0 AND is_hypothetical = 0);

    IF @ObjectId IS NULL OR @IndexId IS NULL OR NOT EXISTS
    (
        SELECT 1 FROM sys.partitions
        WHERE object_id = @ObjectId AND index_id = @IndexId
          AND partition_number = @PartitionNumber
    )
        THROW 51003, 'Specify an existing rowstore index and partition.', 1;

    SELECT partition_number, alloc_unit_type_desc, index_level, page_count,
           avg_fragmentation_in_percent, avg_page_space_used_in_percent
    FROM sys.dm_db_index_physical_stats
         (DB_ID(), @ObjectId, @IndexId, @PartitionNumber, @Mode)
    WHERE alloc_unit_type_desc = 'IN_ROW_DATA' AND index_level = 0;
END
ELSE
    PRINT 'Physical scan skipped. Enable only for one reviewed target.';

DROP TABLE #RebuildIndexParts;
DROP TABLE #RebuildFiles;
```

LIMITED może generować zauważalne I/O nawet na jednym dużym indeksie i nie zwraca avg_page_space_used_in_percent. SAMPLED pozwala oszacować gęstość stron, ale może być kosztowny (dla struktur poniżej 10 000 stron skanuje wszystkie strony). Nie uruchamiam go dla całej wieloterabajtowej bazy. W AG nawet odczyt na replice secondary może kolidować z REDO. Pomiar planuję w ustalonym oknie i kontroluję obciążenie.

## 8. REBUILD, REORGANIZE czy nic?

| Obserwacja | Decyzja |
|---|---|
| Brak mierzalnego problemu wydajności | Nie przebudowuję tylko z powodu procentu fragmentacji |
| Problem z estymacją planu | Rozważam selektywną aktualizację statystyk |
| Korzyść z poprawy fizycznej organizacji stron i odpowiedni budżet | Rozważam REBUILD określonego indeksu lub partycji |
| Potrzeba stopniowej konserwacji i mały margines | Analizuję REORGANIZE; wymaga wolnego miejsca w pliku, może generować znaczny LOG i nie aktualizuje statystyk |
| Krótkie okno serwisowe i wspierany scenariusz | Rozważam ONLINE=ON i RESUMABLE=ON; pauza zachowuje obie struktury, nie usuwa kosztu przestrzeni |

Przed użyciem ONLINE i RESUMABLE sprawdzam edycję i ograniczenia konkretnego indeksu. RESUMABLE nie współpracuje z SORT_IN_TEMPDB=ON. Nie dodaję automatycznie MAXDOP ani FILLFACTOR na podstawie magicznej liczby; najpierw oceniam obciążenie i profil zapisów.

## 9. Checklista przed maintenance

- [ ] Kwalifikacja na podstawie zapytań i pomiarów, nie samej fragmentacji.
- [ ] Identyfikacja grupy plików, partycji, LOB oraz bieżących alokacji.
- [ ] Budżet pojemności z zapasem na każdy rzeczywisty wolumen.
- [ ] Sprawdzenie LOG, tempdb, ADR, AG/replikacji i aktywnych operacji.
- [ ] Zweryfikowany backup i ścieżka odzyskiwania oraz okno serwisowe.
- [ ] Pilot na reprezentatywnym mniejszym indeksie i zapis zużycia zasobów.
- [ ] Limity zatrzymania pracy: rezerwa dysku, LOG, I/O, blokady, czas i opóźnienia HA.
- [ ] Pomiar efektu po zakończeniu i aktualizacja polityki maintenance.

Dla ogromnych struktur z naszego przykładu nie uruchamiam masowej przebudowy. Skaluję działania od konkretnych kandydatów, po weryfikacji w laboratorium i zatwierdzeniu warunków produkcyjnych.

## Podsumowanie

Fragmentacja jest tylko jednym z sygnałów. Przy bazie wieloterabajtowej ważniejsze od prostego progu procentowego bywają realne wykorzystanie indeksu, gęstość stron, budżet pojemności oraz wpływ na całą instancję. Dobrze zaprojektowany proces maintenance odpowiada na dwa pytania: czy jest nam potrzebny i czy możemy wykonać go bezpiecznie.

**Najlepszy REBUILD to nie ten, który uruchomiliśmy. To ten, którego koszt potrafimy uzasadnić mierzalnym efektem.**

## Dokumentacja Microsoft

- [Optimize index maintenance](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/reorganize-and-rebuild-indexes?view=sql-server-ver16)
- [Disk space requirements for index DDL](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/disk-space-requirements-for-index-ddl-operations)
- [Transaction log disk space for index operations](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/transaction-log-disk-space-for-index-operations)
- [Online index operation guidelines](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/guidelines-for-online-index-operations)
- [Database files and filegroups](https://learn.microsoft.com/en-us/sql/relational-databases/databases/database-files-and-filegroups)
- [sys.database_files](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-database-files-transact-sql)
- [sys.dm_os_volume_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-os-volume-stats-transact-sql)
- [sys.dm_db_partition_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-partition-stats-transact-sql)
- [sys.dm_db_index_physical_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-db-index-physical-stats-transact-sql)
- [sys.dm_db_log_space_usage](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-log-space-usage-transact-sql?view=sql-server-ver16)
