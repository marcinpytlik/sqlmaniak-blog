---
title: "Jak zapisać wynik procedury składowanej do tabeli w SQL Server? INSERT EXEC i jego pułapki"
date: 2026-12-27T21:50:00+01:00
draft: true
translationKey: "sql-server-capture-procedure-results"
slug: "sql-server-wynik-procedury-do-tabeli"
description: "INSERT SELECT, INSERT EXEC, SELECT INTO, zmienne tabelaryczne, dynamiczny SQL i kontrakt zestawu wynikowego w SQL Server."
categories: ["SQL Server"]
tags: ["SQL Server 2022","T-SQL","Procedury składowane","INSERT EXEC","TempDB","DBA"]
---

## Procedura zwraca dane. Co dalej?

Niejednokrotnie potrzebujemy wyników procedury składowanej nie w aplikacji ani w oknie SSMS, lecz w innej tabeli: do dalszej analizy, raportowania, monitoringu albo utrwalenia stanu na dany moment.

Odpowiedź wydaje się prosta: INSERT INTO … EXEC. Ale czy zawsze jest to właściwe rozwiązanie? Co się stanie, kiedy inna procedura zacznie zwracać dodatkowy SELECT albo wewnątrz niej pojawi się kolejny INSERT EXEC?

Pokażę kilka różnych sposobów. Ich wybór zależy od tego, czy kontrolujemy kod zwracający dane, czy rezultat chcemy zachować tymczasowo, czy zapisujemy go na stałe.

## 1. Przygotowanie laboratorium

Przykłady przeznaczone są dla SQL Server 2019/2022. Utwórz nową, pustą bazę laboratoryjną, wybierz ją w SSMS i wykonuj bloki w kolejności w jednym połączeniu. Nie uruchamiaj demonstracji w produkcji. Dane są fikcyjne. Polecenia GO rozdzielają partie w SSMS/sqlcmd; nie są składnią T-SQL. Przy ponownym uruchomieniu użyj świeżej bazy i sesji; poniższy kod nie zastępuje istniejących obiektów.

```sql
CREATE SCHEMA CaptureLab;
GO

CREATE TABLE CaptureLab.Customer
(
    CustomerId int NOT NULL PRIMARY KEY,
    CustomerName nvarchar(100) NOT NULL,
    IsActive bit NOT NULL
);

INSERT INTO CaptureLab.Customer (CustomerId, CustomerName, IsActive)
VALUES (1, N'Ada', 1), (2, N'Max', 0), (3, N'Iga', 1);

CREATE TABLE CaptureLab.CustomerSnapshot
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL,
    CapturedAtUtc datetime2(7) NOT NULL
);
GO
```

Tabela zawiera dwóch aktywnych klientów i jednego nieaktywnego. Druga tabela przechowuje migawki.

## 2. INSERT INTO … SELECT: najprostszy przypadek

Jeżeli procedura sama wykonuje zapytanie i znamy tabelę docelową, nie ma potrzeby zwracać danych po to, aby je później przechwycić.

```sql
CREATE PROCEDURE CaptureLab.SaveActiveCustomers
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @CapturedAtUtc datetime2(7) = SYSUTCDATETIME();

    INSERT INTO CaptureLab.CustomerSnapshot
        (CustomerId, CustomerName, CapturedAtUtc)
    SELECT CustomerId, CustomerName, @CapturedAtUtc
    FROM CaptureLab.Customer
    WHERE IsActive = 1;
END;
GO
EXEC CaptureLab.SaveActiveCustomers;

SELECT CustomerId, CustomerName, CapturedAtUtc
FROM CaptureLab.CustomerSnapshot
ORDER BY CustomerId;
GO
```

Pierwsze wywołanie zapisze dwa wiersze z jednym znacznikiem czasu UTC. Kolejne wywołanie doda nową migawkę; nie jest to mechanizm idempotentny. W prawdziwym procesie zaprojektowałbym identyfikator przebiegu (RunId), klucz unikalny odpowiedni do celu i obsługę ponowienia.

Zaleta: jawny kontrakt kolumn, możliwość zastosowania ograniczeń oraz decyzja o zapisie w miejscu, w którym powstają dane.

## 3. INSERT INTO … EXEC: kiedy procedura już istnieje

Co zrobić, jeśli istnieje procedura dostarczająca zestaw wynikowy, a nie chcemy lub nie możemy jej przebudować?

```sql
CREATE PROCEDURE CaptureLab.GetCustomers
    @IsActive bit
AS
BEGIN
    SET NOCOUNT ON;
    PRINT N'Reading customers';

    SELECT CustomerId, CustomerName
    FROM CaptureLab.Customer
    WHERE IsActive = @IsActive;
END;
GO

CREATE TABLE #Captured
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

INSERT INTO #Captured (CustomerId, CustomerName)
EXEC CaptureLab.GetCustomers @IsActive = 1;

SELECT CustomerId, CustomerName
FROM #Captured ORDER BY CustomerId;
GO
```

Oczekujemy dwóch wierszy: Ada i Iga. PRINT nie blokuje INSERT EXEC: zwraca komunikat informacyjny, a nie tabelaryczny zestaw wynikowy. SET NOCOUNT ON usuwa komunikaty liczby zmienionych wierszy, nie usuwa wyników SELECT.

Ważne jest dopasowanie kolumn **według pozycji**, nie według nazwy. Liczba kolumn musi być zgodna z listą docelową, a ich wartości muszą dać się bezpiecznie zapisać w typach docelowych, z uwzględnieniem długości, precyzji i NULL. Jawne listy kolumn są obowiązkowym nawykiem. Nie należy traktować konwersji niejawnych jako gwarancji zgodności.

## 4. Jak ustalić kontrakt wyniku, zanim utworzymy tabelę?

SQL Server potrafi analizować metadane pierwszego zestawu wynikowego bez wykonywania procedury.

```sql
EXEC sys.sp_describe_first_result_set
    @tsql = N'EXEC CaptureLab.GetCustomers @IsActive = @p;',
    @params = N'@p bit';

SELECT column_ordinal, name, system_type_name, is_nullable,
       error_number, error_message
FROM sys.dm_exec_describe_first_result_set_for_object
    (OBJECT_ID(N'CaptureLab.GetCustomers'), 0)
ORDER BY column_ordinal;
GO
```

Sprawdź pozycję, typ i nullowalność. To punkt wyjścia do definicji tabeli, a nie pełny test kontraktu. Metadane dotyczą pierwszego możliwego zestawu; procedury tworzące tabele tymczasowe albo budujące nierozpoznawalny dynamiczny SQL mogą nie dać się opisać. Różne ścieżki IF/ELSE mogą prowadzić do konfliktu metadanych. Testuj również rzeczywiste parametry i wykonania.

WITH RESULT SETS przy zwykłym EXEC pozwala zadeklarować oczekiwany kształt, lecz nie wolno używać tej opcji w INSERT EXEC.

## 5. Dwa zestawy wynikowe: często pomijana pułapka

Nie jest prawdą, że INSERT EXEC zawsze wymaga dokładnie jednego SELECT. Kolejne zwracane zestawy mogą zostać załadowane, jeżeli wszystkie pasują do tabeli docelowej.

```sql
CREATE PROCEDURE CaptureLab.GetTwoSets
AS
BEGIN
    SET NOCOUNT ON;
    SELECT 10 AS CustomerId, CAST(N'First' AS nvarchar(100)) AS CustomerName;
    SELECT 20 AS AnotherId, CAST(N'Second' AS nvarchar(100)) AS AnotherName;
END;
GO

CREATE TABLE #TwoSets
(
    Id int NOT NULL,
    Name nvarchar(100) NOT NULL
);

INSERT INTO #TwoSets (Id, Name)
EXEC CaptureLab.GetTwoSets;

SELECT Id, Name FROM #TwoSets ORDER BY Id;
GO
```

Oczekiwane są dwa wiersze: 10/First i 20/Second. Nazwa kolumny w drugim zestawie jest inna, a mapowanie nadal odbywa się pozycyjnie. Dodatkowy SELECT w procedurze może więc nie wywołać błędu i zmienić znaczenie zapisanych danych. Jeśli zwróci niekompatybilny zestaw, polecenie może zakończyć się błędem.

W produkcyjnym API procedury, której konsumenci używają INSERT EXEC, definiuję jeden stabilny zestaw danych. Informacje diagnostyczne przekazuję osobnym kanałem, a nie przypadkowymi SELECT.

## 6. Błąd 8164: zagnieżdżanie INSERT EXEC

Sytuacja staje się ciekawsza, gdy jedna procedura wykorzystuje tę technikę do przechwycenia innej. Spróbujmy przechwycić również jej wynik.

```sql
CREATE PROCEDURE CaptureLab.GetViaCapture
AS
BEGIN
    SET NOCOUNT ON;
    CREATE TABLE #InnerCapture
    (
        CustomerId int NOT NULL,
        CustomerName nvarchar(100) NOT NULL
    );

    INSERT INTO #InnerCapture (CustomerId, CustomerName)
    EXEC CaptureLab.GetCustomers @IsActive = 1;

    SELECT CustomerId, CustomerName FROM #InnerCapture;
END;
GO

CREATE TABLE #OuterCapture
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

BEGIN TRY
    INSERT INTO #OuterCapture (CustomerId, CustomerName)
    EXEC CaptureLab.GetViaCapture;
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS ErrorNumber,
           ERROR_MESSAGE() AS ErrorMessage,
           XACT_STATE() AS TransactionState;
END CATCH;
GO
```

Oczekiwany błąd to 8164, ponieważ aktywne INSERT EXEC nie może rozpocząć kolejnego INSERT EXEC w tym samym lokalnym łańcuchu wykonania. Samo zagnieżdżanie EXEC jest dozwolone; ograniczenie dotyczy właśnie przechwytywania.

Istnieje też błąd 3915: ROLLBACK wewnątrz wykonywanego w ten sposób kodu jest niedozwolony. Dlatego nie należy uznawać procedury z efektami ubocznymi i własną obsługą transakcji za zwykły SELECT. Nie obchodzę 8164 przy pomocy loopback linked servera: wprowadzilibyśmy osobne połączenie, nowe zależności, ryzyko blokowania i inne zasady transakcyjne. Zamiast tego zmieniam sposób udostępniania danych.

## 7. Tabela tymczasowa, zmienna tabelaryczna czy SELECT INTO?

```sql
DECLARE @Customers TABLE
(
    CustomerId int NOT NULL PRIMARY KEY,
    CustomerName nvarchar(100) NOT NULL
);

INSERT INTO @Customers (CustomerId, CustomerName)
SELECT CustomerId, CustomerName
FROM CaptureLab.Customer
WHERE IsActive = 1;

SELECT CustomerId, CustomerName
FROM @Customers ORDER BY CustomerId;
GO

SELECT CustomerId, CustomerName
INTO #ActiveSnapshot
FROM CaptureLab.Customer
WHERE IsActive = 1;

SELECT CustomerId, CustomerName
FROM #ActiveSnapshot ORDER BY CustomerId;
GO
```

Jeżeli zdefiniujesz zwykłą zmienną tabelaryczną, również możesz użyć jej jako celu INSERT EXEC. Nie myl jej jednak z parametrem tabelarycznym (TVP), który nie może być celem tej instrukcji.

Zmienna tabelaryczna ma zakres partii lub procedury. Może korzystać z tempdb, nie jest gwarantowaną strukturą wyłącznie w pamięci. Przy większych zbiorach rozważyłbym #temp, indeksy i statystyki. Od poziomu zgodności 150 odroczona kompilacja zmiennych tabelarycznych może poprawić estymację początkowej liczby wierszy, ale nie zapewnia statystyk rozkładu kolumn.

SELECT INTO tworzy tabelę i wypełnia ją, więc sprawdza się przy jednorazowych migawkach. Dla zapisu trwałego zamiast #ActiveSnapshot można zaprojektować stałą tabelę, np. CaptureLab.ActiveSnapshot, ale pamiętaj: SELECT INTO nie kopiuje indeksów, ograniczeń ani triggerów. Jeśli druga faza operacji zawiedzie, nowa pusta tabela może pozostać bez jawnej transakcji obejmującej oba kroki. Jeśli tabela już istnieje, wybierz INSERT SELECT.

## 8. Dynamiczny SQL i sp_executesql

INSERT EXEC działa również z parametryzowanym dynamicznym SQL.

```sql
CREATE TABLE #DynamicCapture
(
    CustomerId int NOT NULL,
    CustomerName nvarchar(100) NOT NULL
);

DECLARE @Statement nvarchar(max) =
    N'SELECT CustomerId, CustomerName
      FROM CaptureLab.Customer
      WHERE IsActive = @active;';

INSERT INTO #DynamicCapture (CustomerId, CustomerName)
EXEC sys.sp_executesql @Statement, N'@active bit', @active = 1;

SELECT CustomerId, CustomerName
FROM #DynamicCapture ORDER BY CustomerId;
GO
```

Parametry wartości przekazujemy przez sp_executesql. Nie sklejamy wartości użytkownika w tekst zapytania. W przypadku dynamicznych identyfikatorów potrzebna jest osobna walidacja dozwolonych nazw i QUOTENAME. Schemat wyniku nadal musi być przewidywalny.

## 9. Zamiast procedury: inline table-valued function

Jeżeli operacja jest odczytem i możemy zmienić projekt, dobrym rozwiązaniem jest funkcja tabelaryczna inline.

```sql
CREATE FUNCTION CaptureLab.ActiveCustomers(@IsActive bit)
RETURNS TABLE
AS
RETURN
(
    SELECT CustomerId, CustomerName
    FROM CaptureLab.Customer
    WHERE IsActive = @IsActive
);
GO

SELECT CustomerId, CustomerName
FROM CaptureLab.ActiveCustomers(1)
WHERE CustomerId > 1;

INSERT INTO CaptureLab.CustomerSnapshot
    (CustomerId, CustomerName, CapturedAtUtc)
SELECT CustomerId, CustomerName, SYSUTCDATETIME()
FROM CaptureLab.ActiveCustomers(1);
GO
```

Funkcja uczestniczy w zwykłym zapytaniu: możemy ją filtrować, łączyć z tabelami i wstawiać wynik przez INSERT SELECT. Nie zastępuje procedury realizującej modyfikacje danych lub operacje niedozwolone w UDF. W przypadku wyniku wymagającego kilku etapów można rozważyć jawnie zdefiniowaną tabelę tymczasową utworzoną przez wywołującego i wypełnianą przez procedurę, ale wtedy trzeba przewidzieć zależność od nazwy i schematu oraz zakres sesji.

## 10. Kiedy interesują nas rzeczywiście zmodyfikowane wiersze?

Zapis wykonany na podstawie osobnego SELECT nie zawsze oznacza, że te same wiersze uległy zmianie. Do przechwycenia wartości przed i po DML służy OUTPUT INTO.

```sql
CREATE TABLE #ChangedCustomers
(
    CustomerId int NOT NULL,
    OldIsActive bit NOT NULL,
    NewIsActive bit NOT NULL
);

UPDATE CaptureLab.Customer
SET IsActive = 0
OUTPUT INSERTED.CustomerId, DELETED.IsActive, INSERTED.IsActive
INTO #ChangedCustomers (CustomerId, OldIsActive, NewIsActive)
WHERE CustomerId = 3 AND IsActive = 1;

SELECT CustomerId, OldIsActive, NewIsActive FROM #ChangedCustomers;
GO
```

Oczekujemy CustomerId = 3, OldIsActive = 1, NewIsActive = 0. Dane OUTPUT opisują stan po instrukcji, przed działaniem triggerów; sam fakt zwrócenia wyniku nie jest dowodem zatwierdzenia transakcji. Po błędzie lub rollbacku nie wolno uznawać zwróconych wartości za potwierdzenie trwałego zapisu. Trwały audyt wymaga odpowiedniej tabeli i świadomego projektu transakcji.

## 11. Ściągawka dla DBA i programisty

| Potrzeba | Mechanizm |
|---|---|
| Zapis własnego zapytania | INSERT SELECT |
| Przechwycenie istniejącej procedury | INSERT EXEC, ze stabilnym kontraktem |
| Jednorazowe utworzenie tabeli | SELECT INTO |
| Tymczasowe przetwarzanie dużych zbiorów | #temp, po pomiarach i analizie planu |
| Mały zbiór o lokalnym zakresie | Zmienna tabelaryczna, po pomiarach |
| Dynamiczne zapytanie | Parametryzowane sp_executesql, opcjonalnie INSERT EXEC |
| Wielokrotne użycie logiki odczytu | Widok lub inline TVF |
| Wartości rzeczywiście zmieniane przez DML | OUTPUT INTO |
| Jedna wartość | Parametr OUTPUT; RETURN służy zwykle statusowi |

Jeśli przechwytujesz wynik sp_who2 lub innej procedury administracyjnej, nie buduj długoterminowej umowy na nieudokumentowanym kształcie wyniku. W SQL Server często da się oprzeć diagnostykę na udokumentowanych DMV, np. sys.dm_exec_sessions i sys.dm_exec_requests.

Często najważniejszym pytaniem nie jest „czy potrafię wykonać INSERT EXEC?”, lecz „czy w ogóle potrzebuję procedury jako źródła danych?”. Jeżeli procedura jest częścią interfejsu do aplikacji, stabilność schematu jej wyniku jest tak samo istotna jak stabilność parametrów wejściowych. Dla trwałych migawek dochodzą retencja, uprawnienia, przestrzeń logu, ponowienia i spójność odczytu. Zacznijmy od najprostszego stabilnego rozwiązania, a dopiero później sięgajmy po bardziej rozbudowane mechanizmy.

## Dokumentacja Microsoft Learn

- [INSERT](https://learn.microsoft.com/en-us/sql/t-sql/statements/insert-transact-sql?view=sql-server-ver16)
- [EXECUTE](https://learn.microsoft.com/en-us/sql/t-sql/language-elements/execute-transact-sql?view=sql-server-ver16)
- [sp_describe_first_result_set](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-describe-first-result-set-transact-sql?view=sql-server-ver16)
- [sys.dm_exec_describe_first_result_set_for_object](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-objects/sys-dm-exec-describe-first-result-set-for-object-transact-sql?view=sql-server-ver16)
- [SELECT INTO](https://learn.microsoft.com/en-us/sql/t-sql/queries/select-into-clause-transact-sql?view=sql-server-ver16)
- [table (Transact-SQL)](https://learn.microsoft.com/en-us/sql/t-sql/data-types/table-transact-sql?view=sql-server-ver16)
- [OUTPUT](https://learn.microsoft.com/en-us/sql/t-sql/queries/output-clause-transact-sql?view=sql-server-ver16)
- [Error 8164](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/database-engine-events-and-errors-8000-to-8999?view=sql-server-ver16)
- [Error 3915](https://learn.microsoft.com/en-us/sql/relational-databases/errors-events/database-engine-events-and-errors-3000-to-3999?view=sql-server-ver16)
- [Table variable deferred compilation](https://learn.microsoft.com/en-us/sql/relational-databases/performance/intelligent-query-processing-details?view=sql-server-ver16#table-variable-deferred-compilation)
- [sp_executesql](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-executesql-transact-sql?view=sql-server-ver16)
- [User-defined functions](https://learn.microsoft.com/en-us/sql/relational-databases/user-defined-functions?view=sql-server-ver16)

Przykłady zostały przeanalizowane na podstawie dokumentacji; pokazane wyniki stanowią oczekiwane rezultaty demonstracji, nie pomiar z uruchomionej instancji.
