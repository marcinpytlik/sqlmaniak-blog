---
title: "Historia backupów w msdb się zawiesza – jak znaleźć przyczynę i bezpiecznie uporządkować historię?"
date: 2026-12-27T22:35:00+01:00
draft: true
translationKey: "sql-server-msdb-backup-history-performance"
slug: "sql-server-msdb-wolna-historia-backupow"
description: "Diagnostyka wolnego odczytu historii backupów: waity, rozmiar msdb, poprawne łączenie backupset i backupmediafamily, sp_delete_backuphistory oraz retencja."
categories: ["SQL Server"]
tags: ["SQL Server 2022","msdb","Backup","Restore","DBA","Performance","Retencja"]
---

## Backup działa, ale historia backupów nie odpowiada

Wyobraźmy sobie instancję SQL Server obsługującą dziesiątki baz. Zadania wykonują FULL, DIFF i LOG zgodnie z polityką. Pewnego dnia procedura zwracająca historię backupów zaczyna wykonywać się bardzo długo.

Czy winna jest baza msdb? Brak indeksu? Blokada? A może aplikacja próbuje odebrać setki tysięcy rekordów?

Wcześniej omówiłem [dlaczego poprawny backup nie gwarantuje restore](/posts/backup-wykonal-sie-czy-baze-mozna-odtworzyc/). Tutaj interesuje mnie wydajność samego katalogu historii i bezpieczne zarządzanie nim. Przykłady przeznaczone są dla SQL Server 2019/2022. Nazwy i liczby są ilustracyjne, nie pochodzą z pomiaru produkcyjnego.

## 1. Czy procedura naprawdę się zawiesiła?

Najpierw identyfikuję SPID w aplikacji albo przez Activity Monitor. W innym połączeniu podstawiam jego numer zamiast 0 i wykonuję kilkakrotnie zapytanie, porównując wyniki.

```sql
DECLARE @SessionId int = 0; -- Set the affected session ID.

IF @SessionId <= 0
    THROW 50001, N'Set the affected session ID before running.', 1;

SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       s.session_id, s.status AS SessionStatus,
       s.host_name, s.program_name, s.login_name,
       s.open_transaction_count,
       r.request_id, r.status AS RequestStatus, r.command,
       DB_NAME(r.database_id) AS RequestDatabase,
       r.start_time, r.cpu_time, r.total_elapsed_time,
       r.logical_reads, r.reads, r.writes, r.row_count,
       r.wait_type, r.wait_time, r.wait_resource,
       r.blocking_session_id,
       st.text AS BatchText
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r ON r.session_id = s.session_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
WHERE s.session_id = @SessionId;
```

Obserwuję aktualny wait, blokującego, przyrost CPU, odczytów i elapsed time. Brak aktywnego requestu może oznaczać, że klient nie czeka już na silnik lub jest w innej fazie pracy; LEFT JOIN pozwala nadal zobaczyć istniejącą sesję. Numer SPID może zostać przydzielony ponownie, dlatego potwierdzam tożsamość sesji.

| Obserwacja | Co sprawdzić |
|---|---|
| LCK_M_S / LCK_M_* | Head blocker, otwarte transakcje, równoległy backup lub cleanup |
| PAGEIOLATCH_* | Odczyty z dysku, opóźnienia I/O, plan |
| ASYNC_NETWORK_IO | Liczbę zwracanych wierszy i sposób odbierania danych; nie zawsze winna jest sieć |
| RESOURCE_SEMAPHORE | Grant pamięci, sortowania, cardinality estimates, równoległe obciążenie |
| RUNNABLE / rosnący CPU | Koszt operacji i presję schedulerów |
| Brak aktywnego requestu | Czas po stronie aplikacji, timeout, log klienta |

Wait z pojedynczej próbki nie przesądza o przyczynie. Zbieram kilka obserwacji i pełną sekwencję zdarzeń. W SQL Server 2022 diagnostyka żądań zwykle wymaga VIEW SERVER PERFORMANCE STATE, a odczyt msdb i jej DMV osobnych uprawnień. Tekst SQL oraz dane o kontach i ścieżkach mogą być wrażliwe; nie publikuję ich z produkcji.

## 2. Ile naprawdę waży historia w msdb?

msdb przechowuje m.in. historię backupów, restore, SQL Agent i inne dane operacyjne. Rozmiar całej bazy nie mówi, która tabela jest problemem.

Zamiast zaczynać od kosztownego COUNT(*) na wszystkich tabelach, używam metadanych partycji i sprawdzam użycie logu w msdb.

```sql
USE msdb;

SELECT OBJECT_SCHEMA_NAME(ps.object_id) AS SchemaName,
       OBJECT_NAME(ps.object_id) AS TableName,
       SUM(CASE WHEN ps.index_id IN (0,1)
                THEN ps.row_count ELSE 0 END) AS ApproxRows,
       SUM(ps.reserved_page_count) * 8.0 / 1024 AS ReservedMB,
       SUM(ps.used_page_count) * 8.0 / 1024 AS UsedMB
FROM sys.dm_db_partition_stats AS ps
WHERE ps.object_id IN
(
    OBJECT_ID(N'dbo.backupset'),
    OBJECT_ID(N'dbo.backupmediafamily'),
    OBJECT_ID(N'dbo.backupmediaset'),
    OBJECT_ID(N'dbo.backupfile'),
    OBJECT_ID(N'dbo.backupfilegroup'),
    OBJECT_ID(N'dbo.restorehistory'),
    OBJECT_ID(N'dbo.restorefile'),
    OBJECT_ID(N'dbo.restorefilegroup')
)
GROUP BY ps.object_id
ORDER BY ReservedMB DESC;

SELECT name, type_desc, size * 8.0 / 1024 AS FileSizeMB
FROM sys.database_files;

SELECT total_log_size_in_bytes / 1048576.0 AS LogSizeMB,
       used_log_space_in_bytes / 1048576.0 AS UsedLogMB,
       used_log_space_in_percent
FROM sys.dm_db_log_space_usage;
```

ApproxRows to wartość przybliżona dla heap/indeksu klastrowanego, bez wielokrotnego liczenia wierszy indeksów nieklastrowanych. Rozmiar obejmuje wszystkie indeksy danego obiektu. MB w zapytaniu to jednostki binarne (MiB). Sprawdzam osobno rozmiary danych, logu i faktyczne wolne miejsce na wolumenach.

Nie ma uniwersalnej granicy, po której msdb jest „za duża”. Znaczenie ma tempo wzrostu, plan zapytania, dostępna przestrzeń i wymagania retencji.

## 3. Zaczynam od backupset, nie od całej procedury

Jeśli własna procedura ma kilkanaście joinów, najpierw sprawdzam wąskie zapytanie dla jednej bazy i ostatnich siedmiu dni. Wstaw faktyczną nazwę bazy zamiast ExampleDatabase. Pomiary STATISTICS IO/TIME i rzeczywisty plan zbieram w kontrolowanych warunkach.

```sql
DECLARE @DatabaseName sysname = N'ExampleDatabase';
DECLARE @Since datetime = DATEADD(day, -7, GETDATE());

SET STATISTICS IO ON;
SET STATISTICS TIME ON;

SELECT TOP (100)
       b.backup_set_id, b.database_name,
       b.backup_start_date, b.backup_finish_date,
       b.type, b.is_copy_only,
       b.backup_size, b.compressed_backup_size
FROM msdb.dbo.backupset AS b
WHERE b.database_name = @DatabaseName
  AND b.backup_finish_date >= @Since
ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC;

SET STATISTICS TIME OFF;
SET STATISTICS IO OFF;
```

Predykat po backup_finish_date jest zakresem bez funkcji na kolumnie; optymalizator może wykorzystać odpowiedni istniejący indeks, ale nie gwarantuje to seek ani małego kosztu. TOP z deterministycznym sortowaniem ogranicza wynik, niekoniecznie ilość przeczytanych rekordów. Zwracam tylko kolumny potrzebne odbiorcy.

Jeżeli prosty odczyt jest szybki, analizuję fizyczny plan całej procedury, rzeczywiste i szacowane liczby wierszy, sorty, spill do tempdb oraz różnice między parametrami. Procedurę rozkładam na sprawdzalne zapytania tylko wtedy, gdy ich wykonanie jest bezpieczne; nie uruchamiam w ciemno instrukcji modyfikujących dane.

## 4. Dlaczego join do backupmediafamily może „pomnożyć” wynik?

backupset opisuje zestaw backupowy. backupmediafamily opisuje jego media families; przy striped backup jedna kopia może zostać rozłożona na wiele urządzeń, a przy mirroringu kolejne wiersze odpowiadają lustrzanym kopiom.

Załóżmy ilustracyjnie 100 zestawów, każdy zapisany na 8 urządzeniach bez mirroringu. Po join otrzymamy 800 wierszy. Jeśli zsumujemy backup_size w tym wyniku, ośmiokrotnie przeszacujemy sumę rozmiarów zestawów. Tak samo TOP (100) po join nie musi oznaczać 100 różnych backupów.

Najpierw wybieram 100 zestawów, dopiero potem pokazuję wszystkie ich media.

```sql
DECLARE @DatabaseName sysname = N'ExampleDatabase';
DECLARE @Since datetime = DATEADD(day, -7, GETDATE());

;WITH RecentBackupSets AS
(
    SELECT TOP (100)
           b.backup_set_id, b.media_set_id, b.database_name,
           b.backup_start_date, b.backup_finish_date,
           b.type, b.is_copy_only, b.has_backup_checksums,
           b.backup_size, b.compressed_backup_size,
           b.position
    FROM msdb.dbo.backupset AS b
    WHERE b.database_name = @DatabaseName
      AND b.backup_finish_date >= @Since
    ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC
)
SELECT b.*, m.family_sequence_number, m.mirror, m.physical_device_name
FROM RecentBackupSets AS b
LEFT JOIN msdb.dbo.backupmediafamily AS m
    ON m.media_set_id = b.media_set_id
ORDER BY b.backup_finish_date DESC, b.backup_set_id DESC,
         m.mirror, m.family_sequence_number;
```

Jeśli raport potrzebuje jednego wiersza na backup, nie dołączam urządzeń, albo agreguję ich informacje na poziomie media_set_id. LEFT JOIN pozwala zachować zestaw nawet wtedy, gdy nie ma pasującego wpisu o nośniku.

physical_device_name jest informacją historyczną, współdzieloną przez proces backupu i restore. Nie dowodzi, że plik nadal istnieje, znajduje się pod tą ścieżką ani że bieżące konto ma dostęp. Do faktycznego odtwarzania należy zweryfikować nośniki, pozycję FILE oraz łańcuch LSN.

## 5. Monitoring powinien zwracać odpowiedź, a nie całą historię

Jeżeli chcemy wiedzieć, kiedy ostatnio wykonano FULL, DIFF i LOG, nie potrzebujemy szczegółów każdego urządzenia. Przykład raportu za ostatnie 30 dni:

```sql
DECLARE @Since datetime = DATEADD(day, -30, GETDATE());

SELECT b.database_name,
       MAX(CASE WHEN b.type = 'D' AND b.is_copy_only = 0
                THEN b.backup_finish_date END) AS LastRegularFullInWindow,
       MAX(CASE WHEN b.type = 'I'
                THEN b.backup_finish_date END) AS LastDiffInWindow,
       MAX(CASE WHEN b.type = 'L'
                THEN b.backup_finish_date END) AS LastLogInWindow
FROM msdb.dbo.backupset AS b
WHERE b.backup_finish_date >= @Since
  AND b.type IN ('D', 'I', 'L')
GROUP BY b.database_name
ORDER BY b.database_name;
```

D to backup całej bazy, I różnicowy, L log. Celowo wyłączam COPY_ONLY z kolumny regularnego FULL; kopia COPY_ONLY jest nadal pełną kopią i może być osobno monitorowana.

NULL oznacza brak pasującego wpisu w przyjętym oknie, nie dowód braku backupu w ogóle. Bazy bez żadnych pasujących wpisów nie pojawią się w wyniku; monitor kompletności powinien połączyć raport z inwentarzem baz i uwzględnić oczekiwany model recovery oraz politykę backupu. Nie wyciągam z MAX wniosku o ciągłości łańcucha LSN ani możliwym RPO. W AG historia jest lokalna dla instancji, na której zapisano operację; zbieram dane z właściwych replik i narzędzi backupowych.

## 6. Czy dodawać własny indeks do backupset?

Przed decyzją sprawdzam istniejące indeksy i ich kolumny.

```sql
USE msdb;

SELECT OBJECT_NAME(i.object_id) AS TableName,
       i.name AS IndexName, i.type_desc, i.is_disabled,
       ic.key_ordinal, ic.is_included_column, ic.is_descending_key,
       c.name AS ColumnName
FROM sys.indexes AS i
LEFT JOIN sys.index_columns AS ic
    ON ic.object_id = i.object_id AND ic.index_id = i.index_id
LEFT JOIN sys.columns AS c
    ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id IN
      (OBJECT_ID(N'dbo.backupset'), OBJECT_ID(N'dbo.backupmediafamily'))
ORDER BY i.object_id, i.index_id, ic.is_included_column,
         ic.key_ordinal, ic.index_column_id;
```

Nie tworzę od razu kolejnego indeksu tylko na podstawie sugestii missing index. Backupset i backupmediafamily są tabelami systemowej bazy, używanymi przez SQL Server. Zmiany mogą wpływać na zapis historii, maintenance, aktualizacje i wsparcie. Ewentualne modyfikacje wymagają potwierdzenia wsparcia dla danej wersji, testów i akceptacji. Zwykle wolę ograniczyć zakres raportu, poprawić zapytanie, wprowadzić retencję lub przenieść długoterminową analitykę do własnej bazy z własnymi indeksami.

Nie stosuję NOLOCK jako uniwersalnej optymalizacji: brudne, zduplikowane lub pominięte dane w raporcie backupu mogą wytworzyć fałszywe poczucie bezpieczeństwa.

## 7. Jak bezpiecznie uporządkować historię?

Tu najważniejsza zasada: **nie wykonuj ręcznych DELETE na backupset, backupmediafamily i ich tabelach powiązanych**. Microsoft udostępnia procedurę sp_delete_backuphistory, która zarządza powiązaniami historii backupów i odtworzeń. Nie usuwa fizycznych plików backupu.

Najpierw ustalam retencję wynikającą z potrzeb recovery, audytu i organizacji. Jeśli historia ma wartość długoterminową, eksportuję uzgodniony zakres do osobnego repozytorium i sprawdzam kompletność. Przed zmianą zapewniam świeży, zweryfikowany backup msdb. Liczba 180 dni poniżej jest tylko przykładem, nie rekomendacją dla każdego środowiska. Opcjonalne liczenie może skanować duże tabele, więc wykonuj w odpowiednim czasie.

```sql
-- Optional estimate. May scan large history tables.
-- Execute independently in a controlled time window.
DECLARE @Cutoff datetime = DATEADD(day, -180, GETDATE());

SELECT @Cutoff AS IllustrativeCutoff,
       COUNT_BIG(*) AS BackupSetsOlderThanCutoff
FROM msdb.dbo.backupset
WHERE backup_finish_date < @Cutoff;

SELECT COUNT_BIG(*) AS RestoreEventsOlderThanCutoff
FROM msdb.dbo.restorehistory
WHERE restore_date < @Cutoff;
```

Te liczniki nie są prognozą liczby wszystkich usuwanych wierszy ani czasu operacji: procedura obejmuje również zestawy, media i powiązane dane restore.

Jeśli wieloletnia historia jest duża, planuję usuwanie stopniowo przez kolejno zatwierdzane daty graniczne, od najstarszej części historii, monitorując log, blokady oraz czas. Każde pojedyncze wywołanie nadal może być dużą transakcją; interwał kalendarzowy nie gwarantuje limitu liczby wierszy. Nie owijam serii wywołań w jedną dużą transakcję.

```sql
-- Example only. No deletion executes by default.
-- Confirm retention, archive, verified msdb backup and maintenance window.
-- USE msdb;
-- DECLARE @ApprovedCutoff datetime = '20260101';
-- EXEC dbo.sp_delete_backuphistory @oldest_date = @ApprovedCutoff;
```

Kod jest zakomentowany celowo. Po zatwierdzeniu właściwej daty i okna, administrator może użyć udokumentowanej procedury lub History Cleanup Task. To jest retencja metadanych w msdb, a nie retencja plików .bak/.trn. Dla fizycznych kopii obowiązuje oddzielna polityka uwzględniająca łańcuch odtwarzania. Czyszczenie historii SQL Agent to również osobne zadanie; nie zastępuje purge historii backupów.

Po wykonaniu kontroluję stan logu, liczbę rekordów i powtarzam pomiary zapytań z tymi samymi parametrami. Nie uruchamiam automatycznie SHRINK: zwolnione miejsce wewnątrz pliku może zostać użyte przez przyszłe dane. W regularnym harmonogramie utrzymuję określoną retencję, nie czekam na kolejny incydent.

## 8. Ściągawka diagnostyczna

| Problem | Następny krok |
|---|---|
| Procedura wisi | Sprawdź SPID i waity w kolejnych próbkach |
| Wysoki koszt już bez join | Plan, predykaty, statystyki, istniejące indeksy |
| Dużo wierszy po join | Rozdziel backup_set_id i media families |
| msdb rośnie | Metadane, log, uzgodniona retencja |
| Potrzebna długa analityka | Oddzielna baza raportowa |
| Potrzebne czyszczenie | sp_delete_backuphistory po przeglądzie retencji |
| Ostatni backup jest widoczny | Zweryfikuj nośniki i realny test restore |

Wolna historia backupów nie oznacza automatycznie, że baza msdb jest uszkodzona lub potrzebuje nowego indeksu. Zaczynam od ustalenia, gdzie tracimy czas: w silniku, na blokadach, przez wielkość wyniku czy w kliencie. Dopiero wtedy podejmuję decyzję o zmianie zapytania, raporcie lub retencji. I pamiętam, że historia backupu jest metadanymi, nie gwarancją możliwości odtworzenia.

## Dokumentacja Microsoft Learn

- [Backup history and header information](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/backup-history-and-header-information-sql-server?view=sql-server-ver16)
- [backupset](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupset-transact-sql?view=sql-server-ver16)
- [backupmediafamily](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupmediafamily-transact-sql?view=sql-server-ver16)
- [sp_delete_backuphistory](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-delete-backuphistory-transact-sql?view=sql-server-ver16)
- [System tables](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/system-tables-transact-sql?view=sql-server-ver16)
- [History Cleanup Task](https://learn.microsoft.com/en-us/sql/relational-databases/maintenance-plans/history-cleanup-task-maintenance-plan?view=sql-server-ver16)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.dm_db_partition_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-db-partition-stats-transact-sql?view=sql-server-ver16)

Przykłady zweryfikowano statycznie i z dokumentacją; nie były wykonywane na instancji SQL Server.
