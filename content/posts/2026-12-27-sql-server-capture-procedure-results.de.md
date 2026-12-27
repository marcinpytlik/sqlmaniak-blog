---
title: "Ergebnisse gespeicherter Prozeduren in SQL Server in Tabellen speichern: INSERT EXEC und seine Fallstricke"
date: 2026-12-27T21:50:00+01:00
draft: true
translationKey: "sql-server-capture-procedure-results"
slug: "sql-server-prozedurergebnisse-in-tabellen-speichern"
description: "INSERT SELECT, INSERT EXEC, SELECT INTO, Tabellenvariablen, dynamisches SQL und die Schnittstelle von Ergebnismengen in SQL Server."
categories: ["SQL Server"]
tags: ["SQL Server 2022","T-SQL","Gespeicherte Prozeduren","INSERT EXEC","TempDB","DBA"]
---

## Eine Prozedur liefert Daten. Was nun?

Manchmal benötigen wir das Ergebnis einer gespeicherten Prozedur nicht in einer Anwendung oder im Ergebnisfenster von SSMS, sondern in einer Tabelle: zur weiteren Analyse, für Berichte, Monitoring oder eine historische Momentaufnahme.

INSERT INTO … EXEC scheint die naheliegende Antwort zu sein. Ist das aber immer die richtige Lösung? Was geschieht, wenn eine Prozedur ein zusätzliches SELECT zurückgibt oder ihrerseits INSERT EXEC verwendet?

Die Wahl hängt davon ab, ob wir den Quellcode kontrollieren, ob das Ergebnis nur temporär benötigt wird und ob es dauerhaft gespeichert werden soll.

## 1. Labor vorbereiten

Die Beispiele sind für SQL Server 2019/2022 vorgesehen. Erstelle eine neue, leere Labordatenbank, wähle sie in SSMS aus und führe die Blöcke der Reihe nach in derselben Verbindung aus. Nicht in Produktion ausführen. Alle Daten sind fiktiv. GO trennt Batches in SSMS/sqlcmd und ist keine T-SQL-Syntax. Verwende für eine Wiederholung eine neue Datenbank und Sitzung; der Code ersetzt keine vorhandenen Objekte.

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

Die Tabelle enthält zwei aktive und einen inaktiven Kunden. Die zweite Tabelle speichert Momentaufnahmen.

## 2. INSERT INTO … SELECT: der einfachste Fall

Wenn die Prozedur die Abfrage selbst ausführt und die Zieltabelle bekannt ist, müssen Daten nicht erst ausgegeben und anschließend abgefangen werden.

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

Beim ersten Aufruf werden voraussichtlich zwei Zeilen mit demselben UTC-Zeitstempel eingefügt. Jeder weitere Aufruf fügt eine neue Momentaufnahme hinzu; der Vorgang ist nicht idempotent. Für einen realen Prozess würde ich eine RunId, einen geeigneten eindeutigen Schlüssel und eine Wiederholungslogik vorsehen.

Dieser Ansatz bietet eine explizite Spaltenschnittstelle, die Möglichkeit zur Verwendung von Constraints und Kontrolle über die Speicherung direkt an der Datenquelle.

## 3. INSERT INTO … EXEC: wenn die Prozedur schon existiert

Was tun, wenn eine vorhandene Prozedur eine Ergebnismenge liefert und wir sie nicht umbauen können oder möchten?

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

Erwartet werden zwei Zeilen, Ada und Iga. PRINT verhindert INSERT EXEC nicht: Es gibt lediglich eine Informationsmeldung und keine tabellarische Ergebnismenge aus. SET NOCOUNT ON unterdrückt Meldungen über die Anzahl betroffener Zeilen, nicht die Ergebnisse von SELECT.

Die Zuordnung der Spalten erfolgt **nach Position**, nicht nach Namen. Ihre Anzahl muss zur Zielspaltenliste passen und ihre Werte müssen unter Berücksichtigung von Länge, Genauigkeit und NULL sicher in die Zieltypen geschrieben werden können. Explizite Spaltenlisten sollten selbstverständlich sein. Implizite Konvertierung ist keine Garantie für Kompatibilität.

## 4. Ergebnisschnittstelle vor dem Anlegen der Tabelle ermitteln

SQL Server kann die Metadaten der ersten Ergebnismenge analysieren, ohne die Prozedur auszuführen.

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

Prüfe Position, Typ und NULL-Zulässigkeit. Die Metadaten sind ein Ausgangspunkt für die Tabellendefinition und kein vollständiger Schnittstellentest. Sie betreffen die erste mögliche Ergebnismenge. Prozeduren, die temporäre Tabellen erzeugen oder statisch nicht bestimmbares dynamisches SQL konstruieren, lassen sich möglicherweise nicht beschreiben. Unterschiedliche IF/ELSE-Pfade können Metadatenkonflikte verursachen. Teste auch reale Parameter und Ausführungen.

WITH RESULT SETS erlaubt es bei einem eigenständigen EXEC, die erwartete Form zu deklarieren. Bei INSERT EXEC ist diese Option nicht zulässig.

## 5. Zwei Ergebnismengen: ein häufig übersehener Fallstrick

INSERT EXEC erfordert nicht zwingend genau ein SELECT. Mehrere ausgegebene Ergebnismengen können eingefügt werden, sofern alle zur Zieltabelle passen.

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

Erwartet werden zwei Zeilen: 10/First und 20/Second. Die Spaltennamen des zweiten Ergebnisses unterscheiden sich, die Zuordnung bleibt jedoch positionsbezogen. Ein zusätzliches SELECT kann somit die Bedeutung der gespeicherten Daten unbemerkt verändern. Gibt es eine inkompatible Ergebnismenge zurück, kann die Anweisung fehlschlagen.

Für eine produktive Prozedurschnittstelle, die über INSERT EXEC verwendet wird, definiere ich eine einzige stabile Ergebnismenge. Diagnoseinformationen gehören in einen separaten Kanal, nicht in beiläufige SELECT-Anweisungen.

## 6. Fehler 8164: verschachteltes INSERT EXEC

Eine Prozedur fängt bereits Daten einer anderen ab. Versuchen wir nun, auch ihr Ergebnis abzufangen.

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

Erwartet wird Fehler 8164: Ein aktives INSERT EXEC darf in derselben lokalen Ausführungskette kein weiteres INSERT EXEC starten. Verschachtelte EXEC-Aufrufe an sich sind zulässig; die Einschränkung betrifft das Abfangen von Ergebnissen.

Eine weitere Einschränkung ist Fehler 3915: ROLLBACK innerhalb des auf diese Weise ausgeführten Codes ist nicht zulässig. Eine Prozedur mit Seiteneffekten und eigener Transaktionsbehandlung ist kein gewöhnliches SELECT. Einen Loopback-Linked-Server würde ich nicht als Umgehung für 8164 verwenden: Eine zusätzliche Verbindung, neue Abhängigkeiten, ein Blockierungsrisiko und andere Transaktionsregeln wären die Folge. Besser ist ein neuer Entwurf der Datenschnittstelle.

## 7. Temporäre Tabelle, Tabellenvariable oder SELECT INTO?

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

Auch eine gewöhnliche Tabellenvariable kann Ziel von INSERT EXEC sein. Sie darf jedoch nicht mit einem Tabellenwertparameter (TVP) verwechselt werden, der nicht Ziel dieser Anweisung sein darf.

Eine Tabellenvariable ist auf den Batch oder die Prozedur beschränkt. Sie kann tempdb nutzen und ist nicht garantiert eine reine In-Memory-Struktur. Bei größeren Mengen würde ich #temp, Indizes und Statistiken in Betracht ziehen. Ab Kompatibilitätsgrad 150 kann die verzögerte Kompilierung von Tabellenvariablen die anfängliche Schätzung der Zeilenzahl verbessern, stellt aber keine Verteilungsstatistiken für Spalten bereit.

SELECT INTO erstellt und befüllt eine Tabelle, was für einmalige Momentaufnahmen praktisch ist. Für eine dauerhafte Speicherung könnte eine permanente Tabelle wie CaptureLab.ActiveSnapshot anstelle von #ActiveSnapshot verwendet werden. SELECT INTO übernimmt jedoch keine Indizes, Constraints oder Trigger. Scheitert die zweite Phase, kann ohne explizite Transaktion für beide Schritte eine leere Tabelle bestehen bleiben. Existiert die Zieltabelle bereits, verwende INSERT SELECT.

## 8. Dynamisches SQL und sp_executesql

INSERT EXEC funktioniert auch mit parametrisiertem dynamischem SQL.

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

Werte werden als Parameter an sp_executesql übergeben, statt Benutzereingaben in den Abfragetext einzubauen. Dynamische Bezeichner erfordern eine separate Validierung erlaubter Namen und QUOTENAME. Das Ergebnisschema muss weiterhin vorhersehbar sein.

## 9. Eine Inline-Tabellenwertfunktion statt einer Prozedur

Für reine Leselogik, deren Entwurf wir verändern können, ist eine Inline-Tabellenwertfunktion eine gute Option.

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

Sie ist Bestandteil einer gewöhnlichen Abfrage: Wir können filtern, Joins verwenden und die Daten per INSERT SELECT speichern. Sie ersetzt keine Prozedur, die Daten ändert oder in UDFs unzulässige Operationen ausführt. Bei mehrstufiger Verarbeitung kommt auch eine explizit definierte, vom Aufrufer erzeugte und von der Prozedur befüllte temporäre Tabelle infrage. Dabei müssen Name, Schema und Sitzungsbereich als Abhängigkeiten berücksichtigt werden.

## 10. Was, wenn uns tatsächlich geänderte Zeilen interessieren?

Ein separates SELECT ermittelt nicht unbedingt dieselben Zeilen, die von DML geändert wurden. OUTPUT INTO erfasst Werte vor und nach der Änderung.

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

Erwartet werden CustomerId = 3, OldIsActive = 1 und NewIsActive = 0. OUTPUT zeigt den Stand nach der Anweisung und vor der Ausführung von Triggern. Ausgegebene Zeilen beweisen keinen Commit. Bei einem Fehler oder Rollback dürfen sie nicht als Beleg für eine dauerhafte Speicherung gelten. Dauerhaftes Auditing benötigt eine geeignete Tabelle und einen bewussten Transaktionsentwurf.

## 11. Entscheidungshilfe für DBAs und Entwickler

| Anforderung | Mechanismus |
|---|---|
| Eigene Abfrage speichern | INSERT SELECT |
| Vorhandene Prozedur abfangen | INSERT EXEC mit stabiler Schnittstelle |
| Einmalig eine Tabelle erstellen | SELECT INTO |
| Große Mengen temporär verarbeiten | #temp, nach Messung und Plananalyse |
| Kleine Menge mit lokalem Gültigkeitsbereich | Tabellenvariable, nach Messung |
| Dynamische Abfrage | Parametrisiertes sp_executesql, optional INSERT EXEC |
| Leselogik wiederverwenden | Sicht oder Inline-TVF |
| Durch DML tatsächlich geänderte Werte | OUTPUT INTO |
| Einzelner Wert | OUTPUT-Parameter; RETURN liefert üblicherweise einen Status |

Wer sp_who2 oder eine andere administrative Prozedur abfängt, sollte keine langfristige Schnittstelle auf einem undokumentierten Ergebnisformat aufbauen. Für SQL-Server-Diagnosen bieten sich häufig dokumentierte DMVs wie sys.dm_exec_sessions und sys.dm_exec_requests an.

Die entscheidende Frage lautet oft nicht, ob INSERT EXEC möglich ist, sondern ob eine Prozedur überhaupt die passende Datenquelle darstellt. Bei einer Prozedur als Anwendungsschnittstelle ist ein stabiles Ergebnisschema ebenso wichtig wie stabile Eingabeparameter. Bei dauerhaften Momentaufnahmen sind auch Aufbewahrung, Berechtigungen, Transaktionsprotokoll, Wiederholungen und Lesekonsistenz zu berücksichtigen. Beginnen wir mit der einfachsten stabilen Lösung und wählen komplexere Mechanismen erst bei Bedarf.

## Microsoft-Learn-Dokumentation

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

Die Beispiele wurden anhand der Dokumentation geprüft; die genannten Ergebnisse sind erwartete Demonstrationsergebnisse, keine Messwerte einer laufenden Instanz.
