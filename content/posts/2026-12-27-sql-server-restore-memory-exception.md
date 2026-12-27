---
title: "Memory exception podczas RESTORE w SSMS – czy naprawdę brakuje pamięci SQL Server?"
date: 2026-12-27T22:00:00+01:00
draft: true
translationKey: "sql-server-restore-memory-exception"
slug: "sql-server-restore-memory-exception-ssms"
description: "Jak odróżnić wyjątek pamięci SSMS od błędu silnika podczas RESTORE: DMV, ERRORLOG, weryfikacja backupu, MOVE i dobór buforów."
categories: ["SQL Server"]
tags: ["SQL Server 2022","SSMS","Backup","Restore","Pamięć","DBA","Troubleshooting"]
---

## SSMS zgłosił OutOfMemoryException. Czy restore się nie udał?

Wyobraźmy sobie sytuację: otwieramy kreator Restore Database, wskazujemy plik .bak i otrzymujemy wyjątek pamięci. Pierwszą reakcją często jest zwiększenie RAM albo zmiana max server memory.

Zanim to zrobimy, zadajmy pytanie: **który proces zgłosił błąd?**

W artykule [Backup się wykonał. Czy to oznacza, że bazę można odtworzyć?](/posts/backup-wykonal-sie-czy-baze-mozna-odtworzyc/) pisałem już o weryfikacji kopii i testach recovery. Tutaj skupiam się na diagnostyce konkretnego objawu: wyjątku pamięci podczas pracy z RESTORE.

Przykłady dotyczą SQL Server 2019/2022 na Windows i fikcyjnego laboratorium. Nie są pomiarami ze środowiska produkcyjnego.

## 1. Dwie różne warstwy

SSMS to klient. Operację odtwarzania wykonuje proces sqlservr.exe na serwerze docelowym. Plik .bak nie jest wczytywany w całości do pamięci SSMS ani do RAM silnika; SQL Server przetwarza strumień danych przy użyciu buforów I/O i innych struktur.

| Objaw | Gdzie szukać |
|---|---|
| System.OutOfMemoryException podczas wyboru urządzenia lub rozwijania listy kopii | Proces SSMS, kreator, metadane, log klienta |
| Błąd silnika, np. 701 lub 802, podczas rzeczywistego RESTORE | SQL Server ERRORLOG, zasoby serwera, konfiguracja |
| Kreator przestał odpowiadać | Najpierw niezależna sesja i stan operacji |
| Błąd 3013 | Komunikaty poprzedzające; zwykle to informacja o przerwaniu RESTORE, nie przyczyna |

Starsze wydania SSMS miały architekturę 32-bitową i ograniczoną przestrzeń adresową procesu. Nie utożsamiajmy tego z uniwersalnym limitem 2 GB ani z maksymalnym rozmiarem backupu. SSMS 21, wydany w 2025 roku, jest aplikacją 64-bitową; dotyczy to również nowszej linii SSMS. Większa przestrzeń adresowa zmniejsza niektóre problemy, ale nie wyklucza błędów pamięci. Sprawdź wersję w Help > About i pełny tekst wyjątku.

## 2. Czy RESTORE nadal działa?

Nie uruchamiam drugiego RESTORE w ciemno. Łączę się z tą samą instancją z innego okna lub klienta i sprawdzam:

```sql
SELECT
    SERVERPROPERTY('ServerName') AS InstanceName,
    SERVERPROPERTY('ProductVersion') AS ProductVersion,
    SERVERPROPERTY('Edition') AS Edition,
    SYSDATETIMEOFFSET() AS ObservedAt;

SELECT r.session_id, r.command, r.status, r.start_time,
       r.percent_complete,
       CAST(r.estimated_completion_time / 60000.0 AS decimal(19,2)) AS EstimatedMinutesRemaining,
       r.wait_type, r.wait_time, r.blocking_session_id,
       r.total_elapsed_time,
       s.host_name, s.program_name
FROM sys.dm_exec_requests AS r
LEFT JOIN sys.dm_exec_sessions AS s
    ON s.session_id = r.session_id
WHERE r.command LIKE N'RESTORE%'
ORDER BY r.start_time;
```

Obserwuj kolejne próbki percent_complete, wait_type i czas. Szacowane pozostałe minuty mogą być niedokładne lub wynosić zero. Sam brak wiersza nie dowodzi sukcesu ani awarii: operacja mogła się zakończyć, nie rozpocząć lub nie być widoczna przy bieżących uprawnieniach. Awaria lub zamknięcie klienta nie daje gwarancji, że operacja pozostała aktywna; trzeba sprawdzić serwer.

Sprawdzam także stan docelowej bazy, historię odtwarzania i aktualny ERRORLOG. Zmień fikcyjną nazwę RestoreMemoryLab na właściwą.

```sql
SELECT name, state_desc, recovery_model_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

SELECT TOP (20)
    rh.restore_date, rh.destination_database_name,
    rh.restore_type, rh.recovery,
    bs.database_name AS SourceDatabase,
    bs.backup_start_date, bs.backup_finish_date
FROM msdb.dbo.restorehistory AS rh
LEFT JOIN msdb.dbo.backupset AS bs
    ON bs.backup_set_id = rh.backup_set_id
WHERE rh.destination_database_name = N'RestoreMemoryLab'
ORDER BY rh.restore_date DESC;

EXEC master.dbo.sp_readerrorlog 0, 1, N'Restore';
EXEC master.dbo.sp_readerrorlog 0, 1, N'Error: 701';
```

Historia restore może zawierać wcześniejsze operacje; dopasuj czas i sprawdź stan. Jeżeli błąd wystąpił przed rotacją logu, odczytaj także właściwy archiwalny ERRORLOG. Filtry są jedynie punktem startowym: odczytaj pełną sekwencję komunikatów w okolicach zdarzenia. W SQL Server 2022 DMV wymagają zazwyczaj VIEW SERVER PERFORMANCE STATE (w starszych wersjach VIEW SERVER STATE); odczyt ERRORLOG i msdb ma osobne wymagania uprawnień. Korzystaj z zatwierdzonego konta diagnostycznego.

## 3. Jeżeli błąd pochodzi z silnika, zmierz pamięć

Sprawdzam pamięć hosta i procesu SQL Server przed operacją, w trakcie, jeżeli to możliwe, oraz tuż po problemie:

```sql
SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       total_physical_memory_kb / 1024.0 AS TotalPhysicalMB,
       available_physical_memory_kb / 1024.0 AS AvailablePhysicalMB,
       available_page_file_kb / 1024.0 AS AvailablePageFileMB,
       system_memory_state_desc
FROM sys.dm_os_sys_memory;

SELECT physical_memory_in_use_kb / 1024.0 AS SqlPhysicalMB,
       virtual_address_space_committed_kb / 1024.0 AS SqlVirtualCommittedMB,
       process_physical_memory_low,
       process_virtual_memory_low
FROM sys.dm_os_process_memory;

SELECT name, value_in_use
FROM sys.configurations
WHERE name IN (N'min server memory (MB)', N'max server memory (MB)');

SELECT TOP (15) type, SUM(pages_kb) / 1024.0 AS AllocatedPagesMB
FROM sys.dm_os_memory_clerks
GROUP BY type
ORDER BY SUM(pages_kb) DESC;
```

Pojedynczy pomiar nie jest dowodem presji. Flagi process_physical_memory_low / process_virtual_memory_low i trend dostępnej pamięci pomagają ustalić kierunek analizy. Memory clerks pokazują alokacje śledzone przez SQL Server; suma pages_kb nie stanowi kompletnej miary pamięci procesu.

max server memory nie jest limitem wszystkich alokacji sqlservr.exe. Należy zostawić rezerwę dla systemu, pozostałych usług, buforów backup/restore i innych alokacji poza tym limitem. Nie zwiększaj tej wartości odruchowo: na zatłoczonym serwerze może to pogorszyć sytuację. Nie czyść plan cache ani nie restartuj instancji bez analizy i zatwierdzonego okna serwisowego.

Na stacji klienta porównuję zużycie Private Bytes i commit procesu SSMS z działaniem innych programów, moment błędu i zdarzenia Application/System w Windows. Uruchomienie SSMS jako administrator nie zmienia architektury procesu, nie dodaje pamięci i nie nadaje automatycznie uprawnień kontu usługi SQL Server.

## 4. Sprawdź backup i przygotuj właściwą ścieżkę

Jeżeli klient GUI jest problemem, używam prostego zapytania T-SQL w edytorze lub sqlcmd. Nie zaczynam od WITH REPLACE.

Przykład zakłada pojedynczą kopię FULL, jedną parę plików danych/logu i backup z sumą kontrolną. Ścieżki, nazwy logiczne i FILE = 1 są fikcyjnymi wartościami. Ustal faktyczne wartości na podstawie metadanych.

```sql
RESTORE HEADERONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak';

RESTORE FILELISTONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1;
```

HEADERONLY pozwala wybrać właściwą pozycję zestawu backupowego (Position), typ kopii, daty i HasBackupChecksums. FILELISTONLY pokazuje nazwy logiczne, oryginalne ścieżki i rozmiary plików. Przy striped backup podaj wszystkie wymagane urządzenia DISK, nie tylko pierwszy plik.

Sprawdzam dostęp konta usługi SQL Server do źródłowego pliku i katalogów docelowych. Ścieżka lokalna odnosi się do serwera, na którym działa silnik, a nie do mojego komputera. Dla UNC należy zweryfikować uprawnienia udziału i NTFS. Kontroluję rzeczywiste rozmiary wszystkich plików z FILELISTONLY, wolną przestrzeń na odpowiednich wolumenach i zapas na wzrost. Skompresowany .bak o rozmiarze 100 GiB nie oznacza, że po odtworzeniu baza zajmie 100 GiB.

Dodatkowo: niższa wersja silnika nie odtworzy kopii z wyższej wersji. Kopia szyfrowana/TDE może wymagać odpowiedniego certyfikatu lub klucza z kluczem prywatnym. Błędy dostępu, odczytu nośnika, kolizji plików, miejsca i szyfrowania mają własne komunikaty; nie klasyfikujmy ich jako OOM tylko dlatego, że wystąpiły w kreatorze.

## 5. VERIFYONLY nie jest testem recovery

Dla przykładu z HasBackupChecksums = 1:

```sql
RESTORE VERIFYONLY
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1, CHECKSUM, STOP_ON_ERROR,
     MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
     MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf';
```

Jeśli kopia nie ma sum kontrolnych, nie wymuszaj CHECKSUM: wykonaj adekwatną weryfikację i zaplanuj test odtworzenia. STOP_ON_ERROR pozwala przerwać weryfikację po wykryciu błędu. MOVE w VERIFYONLY pomaga sprawdzić planowane miejsca i potencjalne kolizje; nie tworzy jeszcze plików bazy. VERIFYONLY sprawdza czytelność i kompletność zestawu oraz sumy kontrolne, gdy dostępne, ale nie weryfikuje pełnej struktury logicznej danych.

Po udanej weryfikacji, na odizolowanej instancji laboratoryjnej, wykonuję restore do **nowej** bazy. Przedtem ręcznie upewniam się, że pliki docelowe nie istnieją także na poziomie systemu plików, ścieżki są poprawne i wszystkie pliki mają swoje MOVE. Poniższe warunki sprawdzają bazę i pliki zarejestrowane w instancji, nie zastępują tej kontroli.

```sql
USE master;

IF DB_ID(N'RestoreMemoryLab') IS NOT NULL
    THROW 50001, N'Destination database already exists. Stop.', 1;

IF EXISTS
(
    SELECT 1
    FROM sys.master_files
    WHERE physical_name IN
    (
        N'D:\LabData\RestoreMemoryLab.mdf',
        N'L:\LabLog\RestoreMemoryLab.ldf'
    )
)
    THROW 50002, N'Target file already registered. Stop.', 1;

RESTORE DATABASE [RestoreMemoryLab]
FROM DISK = N'X:\LabBackup\ExampleFull.bak'
WITH FILE = 1,
     MOVE N'ExampleData' TO N'D:\LabData\RestoreMemoryLab.mdf',
     MOVE N'ExampleLog'  TO N'L:\LabLog\RestoreMemoryLab.ldf',
     CHECKSUM, STOP_ON_ERROR, RECOVERY, STATS = 5;
```

Nie ma WITH REPLACE; nie nadpisujemy istniejącej bazy. RECOVERY jest właściwe dla samodzielnego odtworzenia pełnej kopii. W łańcuchu FULL + DIFF + LOG w odpowiednich etapach stosuje się NORECOVERY i dopiero ostatni krok kończy RECOVERY.

Jeżeli używamy klasycznego sqlcmd z prawidłowo skonfigurowanym uwierzytelnieniem Windows, zapisany i zweryfikowany skrypt można uruchomić np. poleceniem `sqlcmd -S "LABSQL" -E -b -i "RestoreLab.sql"`. Opcja -b pozwala uzyskać niezerowy kod zakończenia przy błędzie; nadal zapisuj pełne komunikaty. Nie wyłączaj weryfikacji certyfikatu TLS tylko po to, aby połączenie zadziałało.

## 6. BUFFERCOUNT i MAXTRANSFERSIZE: ile pamięci potrzeba?

Jednym z najczęściej kopiowanych „optymalnych” ustawień jest duża liczba buforów i maksymalny transfer 4 MiB. W dokumentacji RESTORE znajdziemy prostą zależność: nominalna przestrzeń buforów to BUFFERCOUNT × MAXTRANSFERSIZE.

```sql
SELECT
    BufferCount,
    MaxTransferMiB,
    BufferCount * MaxTransferMiB AS NominalBufferMiB
FROM (VALUES (64, 1), (128, 4), (256, 4), (512, 4))
    AS v(BufferCount, MaxTransferMiB);
```

512 × 4 MiB daje 2048 MiB samych buforów. Nie jest to kompletna prognoza RAM całej operacji; dochodzi pamięć pozostałych struktur i innych równoległych operacji. Jeżeli ręcznie ustawiamy liczbę buforów zbyt wysoko, sami możemy doprowadzić do błędu alokacji.

Nie kopiuję ustawień z dużego serwera bez pomiarów. Zaczynam od domyślnych parametrów w kontrolowanych warunkach, następnie zmieniam jeden parametr i mierzę czas, zapotrzebowanie pamięci, I/O i obciążenie CPU. Uwzględniam szczególne wymagania FILESTREAM i In-Memory OLTP: przy restore MAXTRANSFERSIZE powinien być przynajmniej taki jak przy backupie, zgodnie z dokumentacją. Większy transfer nie zawsze daje szybszy restore.

## 7. Jak potwierdzić, że problem został rozwiązany?

```sql
SELECT name, state_desc
FROM sys.databases
WHERE name = N'RestoreMemoryLab';

-- Run separately on the isolated restored copy:
-- DBCC CHECKDB (N'RestoreMemoryLab') WITH NO_INFOMSGS, ALL_ERRORMSGS;
```

Stan ONLINE jest wymagany dla samodzielnie odzyskanej kopii, ale nie wystarczy do potwierdzenia integralności. Po recovery uruchamiam pełny DBCC CHECKDB w odizolowanym środowisku, sprawdzam oczekiwane dane i wykonuję test połączenia aplikacji. Uwzględniam zapotrzebowanie CHECKDB na czas, I/O i tempdb. Notuję faktyczny czas odtworzenia, komplet komunikatów i wynik kontroli, a nie sam fakt zniknięcia błędu GUI.

## 8. Ściągawka diagnostyczna

| Wynik obserwacji | Następny krok |
|---|---|
| SSMS ulega awarii, niezależne T-SQL działa | Aktualizacja i diagnostyka klienta; zachowaj pełny błąd |
| RESTORE aktywny | Monitoruj postęp, nie duplikuj polecenia |
| Silnik zgłasza 701/802 | Zbierz próbki pamięci, errorlog, parametry transferu |
| Nie można odczytać .bak | Sprawdź ścieżkę, uprawnienia, komplet urządzeń, nośnik |
| Brak miejsca lub kolizja | Zaplanuj wszystkie MOVE i zweryfikuj rzeczywisty wolny zapas |
| VERIFYONLY przechodzi | Kontynuuj test pełnego restore, CHECKDB i aplikacji |
| 3013 bez kontekstu | Odczytaj pierwotny komunikat poprzedzający błąd |

Najważniejsze: wyjątek pamięci SSMS nie jest automatycznie brakiem pamięci SQL Server, a rozmiar pliku BAK nie określa wymaganej ilości RAM. Dla DBA źródłem prawdy jest operacja silnika, komplet komunikatów i sprawdzony wynik recovery, nie kolor lub stan okna kreatora.

## Dokumentacja Microsoft Learn

- [SSMS 21 release notes](https://learn.microsoft.com/en-us/ssms/release-notes-21)
- [Troubleshoot SQL Server backup and restore operation issues](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/backup-restore/backup-restore-operations)
- [Restore a database to a new location](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/restore-a-database-to-a-new-location-sql-server?view=sql-server-ver16)
- [RESTORE arguments](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-arguments-transact-sql?view=sql-server-ver16)
- [RESTORE VERIFYONLY](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-verifyonly-transact-sql?view=sql-server-ver16)
- [Troubleshoot memory issues](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/troubleshoot-memory-issues)
- [MSSQLSERVER_701](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/mssqlserver-701-database-engine-error?view=sql-server-ver16)
- [Server memory configuration](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/server-memory-server-configuration-options?view=sql-server-ver16)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.sp_readerrorlog](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-readerrorlog-transact-sql?view=sql-server-ver16)

Przykłady przeanalizowano na podstawie dokumentacji; nie były uruchamiane na instancji SQL Server.
