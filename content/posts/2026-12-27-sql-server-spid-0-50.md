---
title: "SPID od 0 do 50 w SQL Server – czy to na pewno sesja systemowa?"
date: 2026-12-27T19:35:00+01:00
draft: true
translationKey: "sql-server-spid-0-50"
slug: "sql-server-spid-0-50"
description: "Jak rozpoznać sesję systemową, zdiagnozować SPID 26 i prawidłowo interpretować blocking_session_id w SQL Server 2022."
categories: ["SQL Server"]
tags: ["SQL Server 2022", "SPID", "DMV", "Blocking", "Wait Statistics", "Diagnostyka", "DBA"]
---

## SPID 26. Co właściwie robi ta sesja?

Wyobraźmy sobie zgłoszenie problemu z wydajnością. Administrator otwiera okno diagnostyczne i widzi, że na liście oczekiwań pojawia się SPID 26.

Pierwsza reakcja: przecież to sesja systemowa. Numery do 50 są zarezerwowane dla SQL Servera, a od 51 zaczynają się sesje użytkowników.

To popularna reguła orientacyjna, ale nie jest wystarczająca do diagnostyki współczesnego SQL Servera. Sesje wewnętrzne mogą mieć również identyfikatory większe niż 50.

Zamiast zgadywać na podstawie numeru, sprawdźmy, co o danej sesji wie silnik.

## 1. SPID, session_id, request_id i task

SPID to historyczna nazwa identyfikatora sesji SQL Server. W nowoczesnych DMV odczytujemy go w kolumnie `session_id`. Numer SPID nie jest identyfikatorem procesu Windows, numerem wątku ani identyfikatorem transakcji.

```sql
SELECT @@SPID AS CurrentSessionId;
```

Ważne rozróżnienia:

| Pojęcie | Co identyfikuje |
|---|---|
| `session_id` | Sesję silnika |
| `request_id` | Konkretne żądanie w ramach sesji |
| Task / worker | Jednostkę pracy / zasób wykonawczy silnika |
| `transaction_id` | Transakcję |

Sesja może istnieć bez aktywnego żądania, a jedno żądanie może obejmować wiele zadań, np. przy wykonaniu równoległym. Numer sesji może też zostać przydzielony innemu połączeniu po zakończeniu poprzedniego. Dlatego w raporcie incydentu zapisuję nie tylko SPID, lecz również czas, instancję i `login_time`.

## 2. Dlaczego zakres 0–50 nie wystarcza?

Przy uruchamianiu instancji SQL Server tworzy sesje wewnętrzne i zadania tła potrzebne do obsługi silnika. Wśród nich są m.in. prace związane z checkpointem, zapisem logu, zarządzaniem pamięcią, wykrywaniem deadlocków czy odzyskiwaniem baz.

Nie budowałbym jednak mapy typu „SPID 26 = zawsze Log Writer”. Nie istnieje uniwersalny, udokumentowany słownik znaczeń wszystkich numerów od 0 do 50, niezależny od wersji i konfiguracji.

W SQL Server 2022 właściwym kryterium jest `sys.dm_exec_sessions.is_user_process`:

- `0` – sesja systemowa;
- `1` – sesja użytkownika (w tym połączenie aplikacji, konta technicznego lub joba).

Sprawdźmy obie grupy na własnej instancji.

```sql
SELECT s.session_id,
       s.is_user_process,
       s.status,
       s.login_name,
       s.login_time,
       r.request_id,
       r.status AS request_status,
       r.command,
       r.wait_type
FROM sys.dm_exec_sessions AS s
LEFT JOIN sys.dm_exec_requests AS r
    ON r.session_id = s.session_id
WHERE s.is_user_process = 0
   OR s.session_id BETWEEN 0 AND 50
ORDER BY s.is_user_process, s.session_id, r.request_id;
```

Zapytanie zwraca zaobserwowane sesje o numerach 0–50 oraz wszystkie widoczne sesje systemowe, także o wyższych identyfikatorach. Nie gwarantuje obecności wiersza dla każdego numeru. Nie gwarantuje też, że zobaczymy sesję systemową powyżej 50 na każdej instancji.

Przydatny jest również szybki test starej reguły:

```sql
SELECT
    s.is_user_process,
    CASE WHEN s.session_id <= 50
         THEN '0-50' ELSE '>50' END AS SessionIdRange,
    COUNT_BIG(*) AS SessionCount
FROM sys.dm_exec_sessions AS s
GROUP BY s.is_user_process,
         CASE WHEN s.session_id <= 50
              THEN '0-50' ELSE '>50' END;
```

Warto wykonać go na różnych instancjach, po starcie oraz podczas normalnego obciążenia. Nie zakładam wyniku z góry.

### Ściągawka DBA: typowe zadania systemowe i ich znaczenie

W raporcie szukaj nazwy rzeczywistej operacji w `command` oraz kontekstu oczekiwania. Poniżej słownik funkcji, które można spotkać w procesach i zadaniach tła. Nazwy funkcji odnoszą się do mechanizmów silnika, nie do gwarantowanych wartości `command` ani konkretnego SPID.

| Zadanie / funkcja silnika | Za co odpowiada | Przykład sygnału diagnostycznego |
|---|---|---|
| Log Writer | Zapisuje rekordy logu transakcyjnego na nośnik, zgodnie z mechanizmem WAL | `LOGMGR_QUEUE` – oczekiwanie na pracę; `WRITELOG` u żądań oczekujących na zapis logu |
| Checkpoint | Inicjuje zapis zmodyfikowanych stron danych, aby ograniczyć ilość pracy przy recovery | `CHECKPOINT_QUEUE`; `SLEEP_BPOOL_FLUSH` przy ograniczaniu tempa I/O |
| Lazy Writer | Utrzymuje dostępność buforów pamięci, w razie potrzeby usuwa z cache strony i zapisuje strony zmodyfikowane | `LAZYWRITER_SLEEP` |
| Ghost Cleanup | Fizycznie usuwa rekordy oznaczone jako usunięte, gdy nie są już potrzebne | `ghost_record_count` w `sys.dm_db_index_physical_stats` dla wybranego obiektu |
| Lock Monitor / Deadlock Monitor | Wykrywa cykle wzajemnego blokowania i wybiera ofiarę deadlocka | `REQUEST_FOR_DEADLOCK_SEARCH` |
| Resource Monitor | Obserwuje stan zasobów, w szczególności presję pamięci, i sygnalizuje silnikowi zmiany | `sys.dm_os_process_memory`, `sys.dm_os_sys_memory` |
| Zadania systemowe na żądanie | Realizują wewnętrzne prace zgłaszane przez silnik | `ONDEMAND_TASK_QUEUE` |
| XE Dispatcher | Przetwarza bufory zdarzeń Extended Events i kieruje dane do celów asynchronicznych | `XE_DISPATCHER_WAIT` |
| XE Timer | Obsługuje wewnętrzne mechanizmy czasowe Extended Events | `XE_TIMER_EVENT` – wewnętrzny typ oczekiwania, bez samodzielnej interpretacji |
| Service Broker Transmitter | Obsługuje przekazywanie wiadomości Service Broker przez połączenia transportowe | `BROKER_TRANSMITTER` |
| Recovery / Redo | Odtwarza zmiany z logu podczas odzyskiwania; w AG także na replice wtórnej | Stan bazy, Error Log oraz dla AG metryki redo |

Przy analizie ghost records ograniczam statystyki fizyczne indeksów do konkretnego obiektu i dobieram tryb skanowania: szeroki DETAILED może być kosztowny, a w LIMITED licznik może być niedostępny.

Nie każdy mechanizm jest reprezentowany przez jedną sesję. Niektóre mają kilka zadań, inne działają okresowo albo zależą od aktywnych funkcji instancji. Przykładowo w AG występuje praca redo na replice wtórnej; nie należy przypisywać tej architektury samemu FCI.

### Wygeneruj własną mapę SPID 0–50

Poniższy skrypt daje dokładnie 51 wierszy: po jednym na każdy numer od 0 do 50. Pokazuje typ widocznej sesji, pierwszy dostępny request (według request_id), liczbę widocznych requestów oraz faktycznie zaobserwowaną operację i wait. Przy wielu requestach rozwiń diagnostykę z sekcji 3.

```sql
;WITH SessionNumbers AS
(
    SELECT CONVERT(smallint, 0) AS SessionId
    UNION ALL
    SELECT CONVERT(smallint, SessionId + 1)
    FROM SessionNumbers
    WHERE SessionId < 50
)
SELECT n.SessionId AS SPID,
       CASE
           WHEN s.session_id IS NULL THEN 'NOT VISIBLE'
           WHEN s.is_user_process = 0 THEN 'SYSTEM'
           WHEN s.is_user_process = 1 THEN 'USER'
           ELSE 'UNKNOWN'
       END AS SessionType,
       s.status AS SessionStatus,
       r.command AS ObservedCommand,
       r.wait_type AS ObservedWait,
       r.request_id AS SampleRequestId,
       COALESCE(r.VisibleRequestCount, 0) AS VisibleRequestCount,
       DB_NAME(r.database_id) AS RequestDatabase,
       s.login_time,
       @@SERVERNAME AS ServerName,
       SERVERPROPERTY('ProductVersion') AS ProductVersion,
       SYSDATETIMEOFFSET() AS CapturedAt
FROM SessionNumbers AS n
LEFT JOIN sys.dm_exec_sessions AS s
    ON s.session_id = n.SessionId
OUTER APPLY
(
    SELECT TOP (1)
           er.request_id, er.command, er.wait_type, er.database_id,
           COUNT_BIG(*) OVER () AS VisibleRequestCount
    FROM sys.dm_exec_requests AS er
    WHERE er.session_id = s.session_id
    ORDER BY er.request_id
) AS r
ORDER BY n.SessionId
OPTION (MAXRECURSION 100);
```

`NOT VISIBLE` oznacza wyłącznie, że w danym momencie nie widzimy wiersza w DMV – nie dowodzi, że numer jest trwale zarezerwowany albo nieużywany. Dotyczy to również SPID 0. Wynik należy zachować razem z wersją instancji i czasem pomiaru, a nie traktować jak standardową mapę SQL Servera.

Jeśli zależy nam na inwentaryzacji wszystkich widocznych procesów systemowych, również powyżej SPID 50, użyjmy wcześniejszego zapytania z `is_user_process = 0`. Dopiero te dwa widoki razem dają praktyczną ściągawkę dla danej instancji.

## 3. SPID 26 – diagnostyka krok po kroku

Poniższe zapytania są odczytowe i przeznaczone dla SQL Server 2022. Zmień wskazany identyfikator na sesję, którą rzeczywiście obserwujesz. Do pełnej widoczności opisanych DMV na tej wersji SQL Server potrzebne jest uprawnienie serwerowe `VIEW SERVER PERFORMANCE STATE`.

**Najpierw sesja:**

```sql
DECLARE @SessionId smallint = 26;

SELECT SYSDATETIMEOFFSET() AS captured_at,
       @@SERVERNAME AS server_name,
       s.session_id,
       s.is_user_process,
       s.login_time,
       s.login_name,
       s.host_name,
       s.program_name,
       s.status,
       s.open_transaction_count,
       s.last_request_start_time,
       s.last_request_end_time
FROM sys.dm_exec_sessions AS s
WHERE s.session_id = @SessionId;
```

W tym momencie wiemy, czy silnik klasyfikuje ją jako systemową. Brak wyniku może oznaczać, że sesja już się zakończyła albo diagnostyka nie ma odpowiednich uprawnień. Nazwa hosta lub aplikacji nie jest niezależnym dowodem tożsamości.

**Następnie aktywne żądania i tekst SQL:**

```sql
DECLARE @SessionId smallint = 26;

SELECT r.session_id,
       r.request_id,
       DB_NAME(r.database_id) AS database_name,
       r.status,
       r.command,
       r.wait_type,
       r.wait_time AS wait_ms,
       r.wait_resource,
       r.blocking_session_id,
       r.cpu_time AS cpu_ms,
       r.total_elapsed_time AS elapsed_ms,
       st.text AS batch_text
FROM sys.dm_exec_requests AS r
OUTER APPLY sys.dm_exec_sql_text(r.sql_handle) AS st
WHERE r.session_id = @SessionId
ORDER BY r.request_id;
```

`OUTER APPLY` pozwala zachować wiersz żądania także wtedy, gdy tekst zapytania nie jest dostępny. Wewnętrzny request nie musi mieć tekstu T-SQL, który da się przedstawić użytkownikowi. `batch_text` oznacza tekst całego dostępnego batcha, niekoniecznie aktualnej pojedynczej instrukcji.

Brak requestu nie oznacza braku sesji ani braku otwartej transakcji.

**Na koniec sprawdź, kto na kogo czeka:**

```sql
DECLARE @SessionId smallint = 26;

SELECT w.session_id AS waiting_session_id,
       w.exec_context_id,
       w.wait_type,
       w.wait_duration_ms,
       w.blocking_session_id,
       w.resource_description,
       b.is_user_process AS blocker_is_user_process
FROM sys.dm_os_waiting_tasks AS w
LEFT JOIN sys.dm_exec_sessions AS b
    ON b.session_id = w.blocking_session_id
WHERE w.session_id = @SessionId
   OR w.blocking_session_id = @SessionId
ORDER BY w.wait_duration_ms DESC;
```

Widok pokazuje zadania oczekujące, a nie listę unikalnych sesji. Jedna sesja może pojawić się w kilku wierszach. Zebrane wskaźniki są bieżącą obserwacją, nie historią całego incydentu. Przy krótkotrwałym problemie wykonaj kilka próbek i skoreluj je z czasem zgłoszenia.

W środowisku produkcyjnym pamiętaj również o ochronie danych diagnostycznych: tekst SQL, nazwy hostów i loginy mogą zawierać informacje wrażliwe.

## 4. SPID 0 w kolumnie blocking_session_id

Warto rozróżnić numer sesji od specjalnych wartości zwracanych przez `sys.dm_exec_requests.blocking_session_id`. W SQL Server 2022:

| Wartość | Znaczenie |
|---:|---|
| `0` lub `NULL` | Brak wskazanej blokującej sesji albo nie można jej zidentyfikować |
| `-2` | Zasób należy do osieroconej transakcji rozproszonej |
| `-3` | Zasób należy do transakcji odroczonego odzyskiwania |
| `-4` | W danej chwili nie można ustalić właściciela blokującego zatrzasku (latch) |
| `-5` | Właściciel nie jest śledzony dla danego typu zatrzasku; sama wartość nie oznacza awarii |
| dodatnia liczba | Identyfikator sesji wskazanej jako blokująca |

Jeżeli widzę `blocking_session_id = 0`, nie interpretuję go jako „sesja systemowa o numerze zero blokuje moją bazę”. Podobnie `-2` nie jest zwykłą sesją użytkownika, którą można zakończyć tak samo jak standardowe połączenie.

## 5. Co może oznaczać oczekiwanie sesji systemowej?

Sesje wewnętrzne wykonują pracę niezbędną do działania bazy. Przykładowo checkpoint inicjuje zapisy zmodyfikowanych stron danych na dysk, log writer obsługuje zapisy logu transakcyjnego, a lock monitor uczestniczy w wykrywaniu deadlocków.

Sama obecność długiego oczekiwania procesu tła nie jest dowodem problemu. Niektóre zadania okresowo czekają na kolejną pracę, inne na zakończenie operacji asynchronicznych.

Jeżeli użytkownicy rzeczywiście odczuwają problem, sprawdzam zasób, na który czeka sesja, czas i liczbę dotkniętych żądań. Koreluję to z deltą waitów, opóźnieniami I/O, stanem odzyskiwania baz, Error Log oraz zdarzeniami XE.

Nie szukam sposobu na usunięcie sesji systemowej. Szukam przyczyny, dla której praca silnika nie może postępować.

## 6. Czy użyć KILL?

Jeśli `is_user_process = 0`, nie próbuję zakończyć sesji poleceniem `KILL`. SQL Server nie pozwala w ten sposób kończyć procesów systemowych.

Jeżeli `is_user_process = 1`, nadal nie oznacza to automatycznej zgody na przerwanie sesji. Najpierw trzeba potwierdzić jej tożsamość, właściciela, transakcję, zależności i wpływ na usługę.

Zwłaszcza w środowisku z dużymi bazami wycofanie zmian może być kosztowne i długotrwałe. Ponowne użycie SPID po zakończeniu starej sesji powoduje dodatkowe ryzyko, jeżeli ktoś ponawia polecenie bez sprawdzenia aktualnej tożsamości.

Gdy wcześniej świadomie zakończono zatwierdzoną do tego sesję użytkownika, postęp rollbacku można odczytać z wariantu `KILL <session_id> WITH STATUSONLY`. Nie kończy on kolejnej sesji ani nie inicjuje wycofania.

## Podsumowanie

SPID 26 nie ma uniwersalnego znaczenia. SPID większy niż 50 nie jest automatycznie połączeniem użytkownika. A zero w kolumnie blokującej sesji to coś innego niż numer SPID.

W pracy DBA numer jest punktem wyjścia. Klasyfikację wykonuję na podstawie `is_user_process`, aktywność analizuję w requestach, a źródło oczekiwania na podstawie zadań i zasobów.

Najważniejsza zasada:

> Nie diagnozuj SQL Servera na podstawie numeru sesji. Diagnozuj rzeczywistą pracę silnika.

### Powiązane artykuły SQLManiak

- [Wait Statistics – od czego zacząć diagnozę](https://sqlmaniak.blog/posts/wait-statistics-sql-server/)
- [Blokowanie, lock waits i timeouty](https://sqlmaniak.blog/posts/blocking-lock-waits-timeouts/)

### Dokumentacja

- [Microsoft Learn – sys.dm_exec_sessions](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-sessions-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_os_waiting_tasks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-waiting-tasks-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – sp_who](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-who-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – KILL](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/kill-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – Thread and task architecture guide](https://learn.microsoft.com/en-us/sql/relational-databases/thread-and-task-architecture-guide?view=sql-server-ver16)
- [Microsoft Learn – Understand and resolve SQL Server blocking problems](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/understand-resolve-blocking)
- [Microsoft Learn – sys.dm_os_wait_stats](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-wait-stats-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – Ghost cleanup process guide](https://learn.microsoft.com/en-us/sql/relational-databases/ghost-record-cleanup-process-guide?view=sql-server-ver16)
- [Microsoft Learn – sys.dm_os_tasks](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-tasks-transact-sql?view=sql-server-ver16)
