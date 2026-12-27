---
title: "Kto blokuje tabelę w SQL Server? Od locka do head blockera"
date: 2026-12-27T22:22:00+01:00
draft: true
translationKey: "sql-server-find-table-head-blocker"
slug: "sql-server-kto-blokuje-tabele-head-blocker"
description: "Diagnostyka blokowania z DMV: łańcuch sesji, sleeping head blocker, otwarte transakcje oraz poprawne mapowanie OBJECT, KEY, PAGE i RID na tabelę."
categories: ["SQL Server"]
tags: ["SQL Server 2022","Blocking","Locks","Head blocker","DBA","T-SQL"]
---

## Kto zablokował moją tabelę?

To jedno z najczęstszych pytań, jakie trafia do DBA. Zwykle pierwszym krokiem jest uzyskanie SPID z kolumny blocking_session_id. Ale czy ten numer rzeczywiście wskazuje przyczynę incydentu?

W artykule [Blokowanie, lock waits i timeouty](/posts/blocking-lock-waits-timeouts/) opisałem korelację tych trzech zjawisk. Tym razem pójdźmy dalej: od konkretnej tabeli, indeksu i zasobu do rzeczywistej sesji oraz jej otwartej transakcji.

Przykłady dotyczą SQL Server 2019/2022 i tabel rowstore. Zapytania diagnostyczne są odczytowe poza lokalną tabelą tymczasową. Laboratorium należy wykonać wyłącznie w nowej, pustej bazie testowej (nigdy w produkcji).

## 1. Kto na kogo czeka?

Najpierw chcę zobaczyć relacje na całej instancji, nie tylko w wybranej bazie. Sesja może posiadać blokady w kilku bazach.

```sql
SELECT SYSDATETIMEOFFSET() AS ObservedAt,
       r.session_id AS WaitingSessionId,
       r.request_id,
       r.blocking_session_id AS BlockingSessionId,
       DB_NAME(r.database_id) AS RequestDatabase,
       r.wait_type, r.wait_time AS WaitMs, r.wait_resource,
       ws.login_name AS WaitingLogin,
       ws.host_name AS WaitingHost,
       bs.login_name AS BlockingLogin,
       bs.host_name AS BlockingHost,
       bs.program_name AS BlockingProgram,
       bs.status AS BlockingSessionStatus,
       bs.open_transaction_count AS BlockingOpenTransactions,
       wt.text AS WaitingBatch
FROM sys.dm_exec_requests AS r
LEFT JOIN sys.dm_exec_sessions AS ws
    ON ws.session_id = r.session_id
LEFT JOIN sys.dm_exec_sessions AS bs
    ON bs.session_id = r.blocking_session_id
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS wt
WHERE r.blocking_session_id <> 0
ORDER BY r.wait_time DESC, r.session_id;
```

To migawka aktualnych żądań. LEFT JOIN do sys.dm_exec_sessions zachowuje także przypadki, w których nie ma odpowiadającej aktywnej sesji; aktywne żądanie po stronie blokującej nie jest wymagane. WaitingBatch zawiera tekst partii, nie zawsze dokładną aktualną instrukcję. RequestDatabase to baza kontekstu żądania, a nie gwarantowana baza zasobu.

| blocking_session_id | Interpretacja |
|---|---|
| 0 / NULL | Brak zidentyfikowanego blokującego |
| > 0 | Identyfikator sesji |
| -2 | Osierocona transakcja rozproszona |
| -3 | Transakcja deferred recovery |
| -4 | Właściciel latcha chwilowo nieustalony |
| -5 | Właściciel tego typu latcha nie jest śledzony |

Wartości ujemne nie są SPID użytkowników. Nie traktujemy każdego oczekiwania jako locka tabeli. Wait typu LCK_M_* wskazuje oczekiwanie na blokadę; latch to inny mechanizm synchronizacji. Sam brak dodatniego SPID nie wyklucza problemu.

W SQL Server 2022 do tych DMV wymagane jest zasadniczo VIEW SERVER PERFORMANCE STATE (w starszych wersjach VIEW SERVER STATE); widoczność metadanych i tekstów może być dodatkowo ograniczona. Wyniki zawierają dane wrażliwe, np. loginy, nazwy hostów i tekst SQL. Przechowuj je w chronionym miejscu.

## 2. Drzewo blokowania: sesja 71 nie musi być przyczyną

Fikcyjny przykład: 74 czeka na 71, 71 na 65. Jeśli zakończymy 71, to nie rozwiązaliśmy problemu 65. Dlatego najpierw utrwalam relacje sesji w #temp i szukam dodatnich kandydatów na korzeń: sesji blokujących, które same nie występują jako oczekujące na zidentyfikowany zasób.

```sql
DROP TABLE IF EXISTS #SqlManiakBlockingEdges;

SELECT DISTINCT
       CONVERT(int, session_id) AS Waiter,
       CONVERT(int, blocking_session_id) AS Blocker
INTO #SqlManiakBlockingEdges
FROM sys.dm_exec_requests
WHERE blocking_session_id <> 0
  AND session_id <> blocking_session_id;

;WITH Roots AS
(
    SELECT DISTINCT e.Blocker AS RootSessionId
    FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker > 0
      AND NOT EXISTS
      (
          SELECT 1 FROM #SqlManiakBlockingEdges AS x
          WHERE x.Waiter = e.Blocker
      )
),
Tree AS
(
    SELECT RootSessionId, RootSessionId AS SessionId,
           CAST(0 AS int) AS Depth,
           CAST('/' + CONVERT(varchar(12), RootSessionId) + '/'
                AS varchar(8000)) AS SessionPath
    FROM Roots
    UNION ALL
    SELECT t.RootSessionId, e.Waiter, t.Depth + 1,
           CAST(t.SessionPath + CONVERT(varchar(12), e.Waiter) + '/'
                AS varchar(8000))
    FROM Tree AS t
    JOIN #SqlManiakBlockingEdges AS e ON e.Blocker = t.SessionId
    WHERE t.Depth < 32
      AND CHARINDEX('/' + CONVERT(varchar(12), e.Waiter) + '/',
                    t.SessionPath) = 0
)
SELECT t.RootSessionId, t.SessionId, t.Depth, t.SessionPath,
       s.status, s.login_name, s.host_name, s.program_name,
       s.open_transaction_count
FROM Tree AS t
LEFT JOIN sys.dm_exec_sessions AS s ON s.session_id = t.SessionId
ORDER BY t.RootSessionId, t.SessionPath
OPTION (MAXRECURSION 100);
```

Depth = 0 to kandydat na head blockera. Kolejne poziomy to jego bezpośrednio lub pośrednio blokowane sesje. Limit 32 poziomów i kontrola ścieżki chronią przed nieograniczonym rozwijaniem pętli. Migawka jest na poziomie sesji, więc MARS i równoległość mogą wprowadzać wiele relacji; brak korzenia (np. cykl lub ujemny identyfikator) wymaga analizy pierwotnych krawędzi i oczekiwań poszczególnych zadań. Nie jest to atomowa migawka wszystkich DMV ani detektor deadlocków.

## 3. Sleeping, ale wciąż blokuje

To szczególnie ważny przypadek. Klient wykonał UPDATE w transakcji, następnie pozostał bezczynny bez COMMIT lub ROLLBACK. Sesja może nie mieć wiersza w dm_exec_requests, choć trzyma blokady. W tej samej sesji diagnostycznej, po utworzeniu #SqlManiakBlockingEdges, sprawdzam:

```sql
SELECT s.session_id, s.status, s.is_user_process,
       s.login_name, s.host_name, s.program_name,
       s.login_time, s.last_request_start_time, s.last_request_end_time,
       s.open_transaction_count,
       ib.event_info AS LastSubmittedInput
FROM sys.dm_exec_sessions AS s
OUTER APPLY sys.dm_exec_input_buffer(s.session_id, NULL) AS ib
WHERE EXISTS
(
    SELECT 1 FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker = s.session_id
)
ORDER BY s.open_transaction_count DESC, s.session_id;

SELECT st.session_id, atr.transaction_id, atr.name,
       atr.transaction_begin_time, atr.transaction_state,
       DB_NAME(dt.database_id) AS TransactionDatabase,
       dt.database_transaction_log_bytes_used,
       dt.database_transaction_log_bytes_reserved
FROM sys.dm_tran_session_transactions AS st
JOIN sys.dm_tran_active_transactions AS atr
    ON atr.transaction_id = st.transaction_id
LEFT JOIN sys.dm_tran_database_transactions AS dt
    ON dt.transaction_id = atr.transaction_id
WHERE EXISTS
(
    SELECT 1 FROM #SqlManiakBlockingEdges AS e
    WHERE e.Blocker = st.session_id
)
ORDER BY atr.transaction_begin_time, st.session_id;
```

LastSubmittedInput nie musi być instrukcją, która wcześniej założyła blokadę. To ostatni dostępny input buffer, nie historia wszystkich poleceń transakcji. Ustalam session_id, login_time, konto, aplikację, identyfikator i wiek transakcji oraz wykorzystanie logu per baza. Liczba bajtów logu jest przesłanką dotyczącą rozmiaru pracy, nie dokładną prognozą czasu rollbacku. Jedna transakcja może być związana z kilkoma sesjami, a jedna sesja z wieloma transakcjami.

Po dłuższym czasie ponownie weryfikuję login_time i bieżący stan, ponieważ SPID mogą być przydzielane ponownie.

## 4. Jak naprawdę przypisać lock do tabeli?

Wiele skryptów próbuje wykonać OBJECT_NAME(resource_associated_entity_id) niezależnie od typu zasobu. To jest błąd. Samo parsowanie wait_resource albo resource_description również nie stanowi uniwersalnego mapowania. Kolumny resource_database_id i resource_description pochodzą z dm_tran_locks, nie z dm_exec_requests.

| resource_type | Znaczenie resource_associated_entity_id |
|---|---|
| OBJECT | object_id w resource_database_id |
| KEY | hobt_id z sys.partitions |
| PAGE / RID | hobt_id, jeśli dostępny |
| HOBT / OIB | hobt_id |
| ALLOCATION_UNIT | allocation_unit_id z sys.allocation_units |

Przy KEY nie chodzi o identyfikator tabeli, tylko o strukturę indeksu lub partycji (HoBt). ALLOCATION_UNIT wymaga odrębnego mapowania jednostki alokacji, a w innych mechanizmach (np. columnstore lub nowsze optimized locking) zasady są inne.

Wybieram bazę zawierającą tabelę. Zmieniam nazwę dbo.BlockingLab na właściwy obiekt i wykonuję skrypt. Dopasowanie po lock_owner_address pozwala skorelować obserwowane oczekiwanie zadania z żądaniem locka; nie zastępuje relacji blokującej ani analizy pełnego zasobu.

```sql
DECLARE @TargetObjectId int = OBJECT_ID(N'dbo.BlockingLab', N'U');

IF @TargetObjectId IS NULL
    THROW 50001, N'Table not found or metadata not visible in current database.', 1;

SELECT DB_NAME(l.resource_database_id) AS ResourceDatabase,
       OBJECT_SCHEMA_NAME(@TargetObjectId) AS SchemaName,
       OBJECT_NAME(@TargetObjectId) AS TableName,
       i.name AS IndexName, p.index_id, p.partition_number,
       l.resource_type, l.resource_subtype,
       l.resource_associated_entity_id, l.resource_description,
       l.request_session_id, l.request_mode, l.request_status,
       l.request_owner_type, l.request_owner_id,
       w.blocking_session_id AS ObservedTaskBlocker,
       w.wait_duration_ms AS TaskWaitMs, w.wait_type AS TaskWaitType
FROM sys.dm_tran_locks AS l
LEFT JOIN sys.partitions AS p
    ON l.resource_database_id = DB_ID()
   AND l.resource_type IN (N'KEY', N'PAGE', N'RID', N'HOBT', N'OIB')
   AND l.resource_associated_entity_id = p.hobt_id
LEFT JOIN sys.indexes AS i
    ON i.object_id = p.object_id
   AND i.index_id = p.index_id
LEFT JOIN sys.dm_os_waiting_tasks AS w
    ON w.resource_address = l.lock_owner_address
   AND w.session_id = l.request_session_id
WHERE l.resource_database_id = DB_ID()
  AND
  (
      (l.resource_type = N'OBJECT'
       AND l.resource_associated_entity_id = @TargetObjectId)
      OR p.object_id = @TargetObjectId
  )
ORDER BY l.request_session_id, l.request_status, l.resource_type;
```

Nie każdy GRANTED jest przyczyną. S, X, U, IX, IS i blokady schematu mają różną kompatybilność. WAIT oznacza oczekiwanie na przyznanie blokady, CONVERT oczekiwanie na zmianę już przyznanej blokady. Występują też statusy low-priority. Obserwacja kilku locków na tym samym obiekcie nie oznacza, że wszystkie dotyczą tego samego zasobu. Pełne dopasowanie zasobu wymaga zgodności pól identyfikujących go w kontekście bazy.

Powyższy skrypt świadomie nie przypisuje do tabeli wszystkich typów zasobów ani nie zgaduje właściciela, gdy HoBt jest niedostępny. Osobno sprawdzam takie PAGE/RID:

```sql
SELECT TOP (100)
       request_session_id, resource_type,
       resource_description, resource_associated_entity_id,
       request_mode, request_status
FROM sys.dm_tran_locks
WHERE resource_database_id = DB_ID()
  AND resource_type IN (N'PAGE', N'RID')
  AND COALESCE(resource_associated_entity_id, 0) = 0
ORDER BY request_session_id, resource_type;
```

Dalsza analiza może wymagać ustalenia file_id i page_id oraz zweryfikowania metadanych strony (np. sys.dm_db_page_info w SQL Server 2019+); nie przypisujmy tych locków do konkretnej tabeli na podstawie samego zera. Brak wyniku mapowania nie dowodzi braku blokady.

## 5. Laboratorium: head blocker bez aktywnego żądania

Utwórz pustą bazę laboratoryjną i wybierz ją w trzech odrębnych połączeniach SSMS (A, B, C). W jednym z nich utwórz tabelę raz:

```sql
CREATE TABLE dbo.BlockingLab
(
    Id int NOT NULL PRIMARY KEY CLUSTERED,
    CounterValue int NOT NULL
);
INSERT INTO dbo.BlockingLab (Id, CounterValue)
VALUES (1, 0), (2, 0);
```

W świeżym połączeniu A:

```sql
-- Session A: fresh lab connection
IF @@TRANCOUNT <> 0
    THROW 50002, N'Use a fresh connection with no transaction.', 1;

BEGIN TRANSACTION;
UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 1 WHERE Id = 1;
SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
-- Leave the transaction open briefly for the lab. Do not disconnect.
```

Po zakończeniu partii A pozostaje otwarta transakcja. Teraz w świeżym połączeniu B:

```sql
-- Session B: another fresh lab connection
IF @@TRANCOUNT <> 0
    THROW 50003, N'Use a fresh connection with no transaction.', 1;

SET LOCK_TIMEOUT 60000;

BEGIN TRY
    BEGIN TRANSACTION;
    UPDATE dbo.BlockingLab SET CounterValue = CounterValue + 10 WHERE Id = 1;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    SELECT ERROR_NUMBER() AS ErrorNumber, ERROR_MESSAGE() AS ErrorMessage;
END CATCH;

SET LOCK_TIMEOUT -1;
```

UPDATE drugiej sesji powinien czekać na zasób modyfikowany przez pierwszą sesję. Użycie UPDATE po obu stronach pozwala zilustrować konflikt zapisów także przy włączonym RCSI. B ma timeout 60 sekund i wycofuje własną transakcję niezależnie od wyniku; po timeout można oczekiwać błędu 1222.

W oknie C, podczas oczekiwania B, wykonaj przykłady z sekcji 1–4, po kolei na tej samej sesji C. Przewidywany obraz: B wskazuje A jako blokującego, A może być sleeping i ma otwartą transakcję; drzewo wskazuje korzeń A, a tabela ujawnia locki, których dokładna granularność i tryb zależą od planu i silnika. To oczekiwane wyniki, nie pomiar z uruchomionej instancji.

Po obserwacji wróć bezwzględnie do tej samej sesji A i wycofaj transakcję:

```sql
-- Session A only, on the same connection used for the lab:
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
SELECT @@SPID AS SessionA, @@TRANCOUNT AS OpenTransactions;
```

Sprawdź, czy B zakończył pracę, i powtórz diagnostykę. W razie przerwania laboratorium zapewnij zakończenie transakcji w obu oknach; nie zostawiaj ich otwartych.

## 6. Czy automatycznie wykonać KILL?

Nie. Najpierw zbieram dowody, oceniam liczbę i wiek blokowanych żądań, otwarte transakcje oraz biznesowy wpływ. Najbezpieczniej jest doprowadzić do prawidłowego zakończenia transakcji w aplikacji, z jej właścicielem.

KILL jest ostatecznym, świadomie zatwierdzonym działaniem. Nie dotyczy sesji systemowej ani wartości ujemnych jak zwykłego SPID. Przed interwencją sprawdzam, czy sesja nadal jest tą samą sesją (login_time, host, program, transakcja). Wycofanie zmian może trwać i nadal utrzymywać blokady; postęp już rozpoczętego rollbacku można obserwować przez KILL <session_id> WITH STATUSONLY. Nie powtarzam zwykłego KILL w ciemno. Nie zamieniam też zapytań na NOLOCK tylko po to, żeby zniknął alert: kosztem może być odczyt niepoprawnych danych.

## 7. Od migawki do historii

DMV pokazują stan aktualny. Do powtarzalnych incydentów stosuję okresowe, lekkie próbki, korelację z timeoutami aplikacji i Extended Events (blocked_process_report po świadomym skonfigurowaniu blocked process threshold). Raport blokowania nie powstaje dla każdego rodzaju oczekiwania. Deadlock to cykl zależności, który silnik rozwiązuje, wybierając ofiarę; do dowodów używam xml_deadlock_report, a nie samego drzewa snapshot.

**Najważniejsze:** identyfikator blokującego to początek diagnostyki, nie jej wynik. Połączenie relacji oczekiwania, właściwego mapowania zasobu oraz informacji o transakcji pozwala dojść od zgłoszenia „tabela jest zablokowana” do przyczyny.

## Dokumentacja Microsoft Learn

- [Understand and resolve blocking](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/understand-resolve-blocking)
- [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_locks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-tran-locks-transact-sql?view=sql-server-ver16)
- [sys.dm_exec_input_buffer](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-input-buffer-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_session_transactions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-tran-session-transactions-transact-sql?view=sql-server-ver16)
- [sys.dm_tran_database_transactions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-tran-database-transactions-transact-sql?view=sql-server-ver16)
- [Blocked process threshold](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/blocked-process-threshold-server-configuration-option?view=sql-server-ver16)
- [KILL](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/kill-transact-sql?view=sql-server-ver16)
