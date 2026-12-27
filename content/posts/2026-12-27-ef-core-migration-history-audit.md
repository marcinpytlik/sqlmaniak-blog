---
title: "EF Core oczami DBA – historia migracji to nie audyt bazy danych"
date: 2026-12-27T19:00:00+01:00
draft: true
translationKey: "ef-core-migration-history-audit"
slug: "ef-core-historia-migracji-audyt"
description: "Co naprawdę mówi __EFMigrationsHistory, jak wykrywać schema drift oraz jakie dowody powinien zachować proces wdrożenia EF Core."
categories: ["EF Core oczami DBA", "SQL Server"]
tags: ["EF Core 10", "SQL Server 2022", "Migracje", "Audyt", "Schema Drift", "Extended Events", "Database DevOps"]
---

## Migracja została wykonana. Ale co zmieniła?

Wyobraźmy sobie zgłoszenie po wdrożeniu aplikacji. Deweloper mówi: migracja przeszła poprawnie. DBA sprawdza tabelę `__EFMigrationsHistory`. Rzeczywiście, pojawił się nowy wpis.

Następnego dnia zapytanie, które wcześniej działało poprawnie, zaczyna wykonywać się znacznie dłużej.

Czy administrator na podstawie tego wpisu może ustalić, czy podczas wdrożenia usunięto indeks, zmieniono typ kolumny albo przebudowano tabelę?

Nie na podstawie samego wpisu. I właśnie tu zaczyna się interesujący temat dotyczący współpracy DBA z zespołem .NET.

## 1. Co naprawdę zawiera historia migracji?

W domyślnej konfiguracji dostawcy SQL Server dla EF Core historia migracji znajduje się w tabeli `__EFMigrationsHistory`. Nazwę i schemat można zmienić w konfiguracji.

```sql
SELECT MigrationId, ProductVersion
FROM dbo.__EFMigrationsHistory
ORDER BY MigrationId;
```

Przykładowy, celowo fikcyjny wynik:

| MigrationId | ProductVersion |
|---|---|
| 20261203080000_InitialCreate | 10.0.15 |
| 20261203100000_AddCustomerIndex | 10.0.15 |
| 20261203120000_AddInvoiceStatus | 10.0.15 |

Wiemy, że w tabeli zarejestrowano trzy identyfikatory migracji oraz odpowiadające im wartości wersji produktu EF Core. W standardowym identyfikatorze początkowa część jest znacznikiem czasu **wygenerowania identyfikatora migracji**, a nie czasem jej wykonania na serwerze.

Nie ma tu tekstu SQL, zakresu zmienionych danych, czasu wykonania, loginu wdrożeniowego, definicji obiektów przed i po zmianie ani skrótu kryptograficznego artefaktu.

To celowy mechanizm ewidencji stanu migracji. EF Core korzysta z niego, aby ustalić, które migracje uważa za zastosowane. Idempotentny skrypt również korzysta z historii. Nie wykonuje jednak pełnej rekonstrukcji ani porównania schematu.

## 2. Mamy kod źródłowy. Co możemy odtworzyć?

Załóżmy, że ostatnia migracja zawierała operacje:

```csharp
protected override void Up(MigrationBuilder migrationBuilder)
{
    migrationBuilder.AddColumn<int>(
        name: "Status",
        table: "Invoices",
        nullable: false,
        defaultValue: 0);

    migrationBuilder.CreateIndex(
        name: "IX_Invoices_Status",
        table: "Invoices",
        column: "Status");
}
```

Możemy odszukać odpowiedni, zamrożony commit i wygenerować skrypt SQL pomiędzy wskazanymi migracjami. Wymaga to właściwego projektu, DbContext, dostawcy i wersji narzędzi EF:

```powershell
dotnet ef migrations script `
    20261203100000_AddCustomerIndex `
    20261203120000_AddInvoiceStatus `
    --output migration.sql
```

Wygenerowany dziś skrypt pokazuje, jakie polecenia wynikają z dostępnego kodu i narzędzi. Nie jest sam w sobie dowodem, że taki sam artefakt został wcześniej uruchomiony na produkcji. Dlatego warto archiwizować dokładnie ten plik, który przeszedł review i został przekazany do wdrożenia.

```powershell
Get-FileHash -Path ./migration.sql -Algorithm SHA256
```

Hash pozwala później porównać integralność artefaktu. Nie potwierdza, że polecenia wykonały się ani że zostały zatwierdzone.

## 3. Mamy tylko SQL Server. Sprawdźmy rzeczywisty stan

Rozważmy przypadek, w którym migracja została zarejestrowana, ale administrator zmienił później indeks niezależnie od aplikacji. Tabela historii może nadal wyglądać tak samo. Stan bazy jest jednak inny.

W danej bazie można odczytać bieżącą definicję kolumn:

```sql
SELECT c.name AS ColumnName,
       t.name AS DataType,
       c.max_length,
       c.precision,
       c.scale,
       c.is_nullable,
       dc.definition AS DefaultDefinition
FROM sys.columns AS c
JOIN sys.types AS t
    ON t.user_type_id = c.user_type_id
LEFT JOIN sys.default_constraints AS dc
    ON dc.object_id = c.default_object_id
WHERE c.object_id = OBJECT_ID(N'dbo.Invoices', N'U')
ORDER BY c.column_id;
```

Oraz definicję indeksów z kolejnością kolumn kluczowych:

```sql
SELECT i.name AS IndexName,
       i.type_desc,
       i.is_unique,
       i.is_disabled,
       i.has_filter,
       i.filter_definition,
       ic.key_ordinal,
       ic.is_included_column,
       ic.is_descending_key,
       c.name AS ColumnName
FROM sys.indexes AS i
JOIN sys.index_columns AS ic
    ON ic.object_id = i.object_id
   AND ic.index_id = i.index_id
JOIN sys.columns AS c
    ON c.object_id = ic.object_id
   AND c.column_id = ic.column_id
WHERE i.object_id = OBJECT_ID(N'dbo.Invoices', N'U')
  AND i.index_id > 0
ORDER BY i.index_id, ic.key_ordinal, ic.index_column_id;
```

Przykłady są odczytowe i celowo dotyczą jednej przykładowej tabeli. Wyniki zależą od uprawnień do metadanych. Brak wiersza nie zawsze oznacza brak obiektu. Nie jest to kompletny ekstraktor schematu.

Możemy potwierdzić, czy oczekiwana kolumna i indeks istnieją, ale nie dowiemy się, kto i kiedy je utworzył. Samo `modify_date` z `sys.objects` też nie rozwiązuje problemu. Dla tabeli lub widoku może zmienić się między innymi przy tworzeniu lub modyfikacji indeksu.

Jeżeli mamy dwie wiarygodne migawki schematu, możemy porównać stan przed i po wdrożeniu. Różnica opisuje zmianę stanu, niekoniecznie jej autora, kolejność operacji ani wszystkie zmiany DML.

## 4. Historia, stan i zdarzenia to trzy źródła wiedzy

| Mechanizm | Co wnosi | Ograniczenie |
|---|---|---|
| `__EFMigrationsHistory` | Zarejestrowany identyfikator i wersja | Brak treści i czasu wykonania |
| Git, artefakt SQL, SHA-256 | Co zamierzano wdrożyć | Brak dowodu wykonania |
| Migawki schematu / Schema Compare | Stan i różnice obiektów | Nie odtwarza całej kolejności operacji |
| SQL Server Audit | Wybrane audytowane operacje i tożsamość | Zależy od konfiguracji, retencji i zakresu; zdarzenie nie jest dowodem COMMIT |
| Extended Events | Wybrane zdarzenia wykonania, sesje i czas | Zależnie od filtrów, konfiguracji i utraty zdarzeń |
| DDL trigger | Informacje z `EVENTDATA()` o obsługiwanych zdarzeniach DDL | Działa w transakcji; wpis może zostać wycofany razem z DDL |

Audyt lub Extended Events trzeba skonfigurować przed zdarzeniem. Nie odzyskają wstecz dowodów, których nigdy nie zapisano albo które usunięto zgodnie z polityką retencji.

Na SQL Server 2022 można rozważyć audyt zmian obiektów schematu i bazy, np. grupy `SCHEMA_OBJECT_CHANGE_GROUP` oraz `DATABASE_OBJECT_CHANGE_GROUP`, i celowaną sesję XE. Zakres powinien wynikać z potrzeb. Pełny tekst SQL lub parametry mogą ujawniać dane wrażliwe, więc dostęp do telemetrii, zakres rejestracji i retencja wymagają świadomego projektu.

## 5. Czy da się połączyć konkretną zmianę z MigrationId?

To ciekawy problem architektoniczny. EF Core zazwyczaj rejestruje migrację po wykonaniu jej operacji. Sam fakt zakończenia instrukcji SQL nie oznacza jeszcze zatwierdzenia transakcji.

Wyobraźmy sobie, że równolegle działa skrypt wdrożeniowy, DBA przebudowuje indeks, a job SQL Agent zmienia dane. Korelacja wyłącznie po czasie może błędnie przypisać niezależne operacje do migracji.

Identyfikator sesji również nie wystarczy: połączenia mogą być ponownie wykorzystywane. Identyfikator transakcji jest użyteczny, ale migracje mogą wykonywać część poleceń poza transakcją, np. przez `migrationBuilder.Sql(..., suppressTransaction: true)`.

Dlatego przy projektowaniu kontrolowanych wdrożeń proponuję jawny identyfikator wykonania, np. `DeploymentId`, nadawany przez pipeline.

```sql
EXEC sys.sp_set_session_context
    @key = N'DeploymentId',
    @value = N'20261227T180000Z-LAB-001';

SELECT SESSION_CONTEXT(N'DeploymentId') AS DeploymentId;
```

To ilustracja punktu korelacji, nie gotowy system audytu. Identyfikator trzeba ustawić na każdym właściwym połączeniu, zadbać o jego obsługę przy ponownym użyciu sesji oraz oddzielnie rejestrować go w wybranym mechanizmie zbierania dowodów. Sama wartość w sesji niczego nie archiwizuje. Każdy użytkownik może ustawić własny kontekst sesji, więc bez kontroli sposobu nadawania wartość nie jest wiarygodna.

## 6. Minimalny kontrakt wdrożeniowy DBA + .NET

Przed wdrożeniem warto uzgodnić:

1. Identyfikator wdrożenia, wersję aplikacji, commit, identyfikatory migracji i hash zatwierdzonego artefaktu.
2. Docelową instancję i bazę, stan migracji oraz migawkę oczekiwanych obiektów przed zmianami.
3. Początek i koniec operacji (UTC), konto wdrożeniowe, status, błędy oraz wynik transakcji, jeśli można go zweryfikować.
4. Dowody z audytu/XE i migawkę stanu po wdrożeniu, wraz z weryfikacją integralności i najważniejszych danych.
5. Oddzielny status dla wdrożenia częściowego lub bez możliwości jednoznacznego powiązania. Nie oznaczamy takiej sytuacji jako PASS.

Dla migracji danych przydatne są również checkpointy, liczby wierszy i uzgodnienie wyników biznesowych. Zmiana schematu sama nie dowodzi, że backfill zakończył się poprawnie.

## 7. Następny krok: Migration Audit Lab

Pomysł na eksperyment: przygotować odizolowaną bazę SQL Server 2022, małą aplikację .NET 10 z EF Core 10, dwie migracje (kolumna i indeks) oraz kontrolowaną zmianę poza EF Core.

Następnie porównać pięć scenariuszy: poprawne wdrożenie, rollback, operację poza transakcją, ręczną zmianę schematu i dwie różne sesje wdrożeniowe. W każdym scenariuszu ocenić, co wynika z historii migracji, audytu, XE i porównania schematu.

Celem przyszłego PoC byłoby ustalenie, kiedy korelacja jest jednoznaczna, kiedy prawdopodobna, a kiedy nie można jej udowodnić. To propozycja laboratorium, nie wyniki już przeprowadzonych testów. W przyszłości taki mechanizm mógłby uzupełnić SQLManiak.DBAMonitor.

## Podsumowanie

Tabela historii odpowiada na pytanie: **którą migrację EF Core zarejestrował jako zastosowaną?**

DBA potrzebuje dodatkowo wiedzieć, co rzeczywiście zmieniono, kiedy, przez kogo, jaki był wynik transakcji i czy baza ma obecnie oczekiwany stan.

Nie rezygnujmy z migracji EF Core. Uzupełnijmy je o proces, który pozostawia dowody, pozwalające odtworzyć historię wdrożenia.

### Dokumentacja

- [Microsoft Learn – Custom Migrations History Table](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/history-table)
- [Microsoft Learn – Applying Migrations](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/applying)
- [Microsoft Learn – Managing Migrations](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/managing)
- [Microsoft Learn – sys.objects](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-objects-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – SQL Server Audit action groups](https://learn.microsoft.com/en-us/sql/relational-databases/security/auditing/sql-server-audit-action-groups-and-actions?view=sql-server-ver16)
- [Microsoft Learn – Extended Events quickstart](https://learn.microsoft.com/en-us/sql/relational-databases/extended-events/quick-start-extended-events-in-sql-server?view=sql-server-ver16)
- [Microsoft Learn – sp_set_session_context](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-set-session-context-transact-sql?view=sql-server-ver16)
