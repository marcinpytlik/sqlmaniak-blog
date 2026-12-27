---
title: "EF Core aus Sicht eines DBA – die Migrationshistorie ist kein Datenbank-Auditprotokoll"
date: 2026-12-27T19:00:00+01:00
draft: true
translationKey: "ef-core-migration-history-audit"
slug: "ef-core-migrationshistorie-audit"
description: "Was __EFMigrationsHistory tatsächlich aussagt, wie sich Schema Drift erkennen lässt und welche Nachweise ein EF-Core-Deployment sichern sollte."
categories: ["EF Core aus Sicht eines DBA", "SQL Server"]
tags: ["EF Core 10", "SQL Server 2022", "Migrationen", "Audit", "Schema Drift", "Extended Events", "Database DevOps"]
---

## Die Migration wurde ausgeführt. Aber was hat sich geändert?

Stellen wir uns eine Störungsmeldung nach dem Deployment einer Anwendung vor. Der Entwickler sagt, die Migration sei erfolgreich gewesen. Der DBA überprüft die Tabelle `__EFMigrationsHistory`. Tatsächlich ist ein neuer Eintrag vorhanden.

Am nächsten Tag benötigt eine Abfrage, die zuvor problemlos lief, deutlich länger.

Kann der Administrator anhand dieses Eintrags feststellen, ob beim Deployment ein Index entfernt, ein Spaltendatentyp geändert oder eine Tabelle neu aufgebaut wurde?

Nicht anhand des Eintrags allein. Und genau hier beginnt ein interessantes Thema der Zusammenarbeit zwischen DBA und .NET-Entwicklung.

## 1. Was enthält die Migrationshistorie tatsächlich?

In der Standardkonfiguration des SQL-Server-Providers für EF Core werden Migrationen in der Tabelle `__EFMigrationsHistory` erfasst. Name und Schema lassen sich konfigurieren.

```sql
SELECT MigrationId, ProductVersion
FROM dbo.__EFMigrationsHistory
ORDER BY MigrationId;
```

Ein bewusst fiktives Beispielergebnis:

| MigrationId | ProductVersion |
|---|---|
| 20261203080000_InitialCreate | 10.0.15 |
| 20261203100000_AddCustomerIndex | 10.0.15 |
| 20261203120000_AddInvoiceStatus | 10.0.15 |

Wir wissen, dass in der Tabelle drei Migrationskennungen und die entsprechenden Produktversionswerte von EF Core erfasst wurden. Bei einer Standardkennung ist der erste Teil der Zeitstempel der **Generierung der Migrationskennung**, nicht der Zeitpunkt ihrer Ausführung auf dem Server.

Die Tabelle enthält weder SQL-Text noch den Umfang der geänderten Daten, die Ausführungszeit, die Deployment-Anmeldung, Objektdefinitionen vor und nach der Änderung oder den kryptografischen Hash des Artefakts.

Sie dient gezielt zur Verwaltung des Migrationszustands. EF Core ermittelt anhand dieser Historie, welche Migrationen als angewendet gelten. Ein idempotentes Skript nutzt diese Historie ebenfalls. Es rekonstruiert oder vergleicht jedoch nicht das vollständige Datenbankschema.

## 2. Wir haben den Quellcode. Was können wir rekonstruieren?

Angenommen, die letzte Migration enthielt folgende Operationen:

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

Wir können den entsprechenden festgeschriebenen Commit ermitteln und ein SQL-Skript zwischen den angegebenen Migrationen generieren. Dazu benötigen wir das passende Projekt, den DbContext, den Provider und die richtige Version der EF-Werkzeuge:

```powershell
dotnet ef migrations script `
    20261203100000_AddCustomerIndex `
    20261203120000_AddInvoiceStatus `
    --output migration.sql
```

Ein heute generiertes Skript zeigt die Anweisungen, die sich aus dem verfügbaren Quellcode und den verwendeten Werkzeugen ergeben. Es ist für sich genommen kein Nachweis dafür, dass in der Vergangenheit genau dieses Artefakt in der Produktionsumgebung ausgeführt wurde. Daher lohnt es sich, exakt die Datei zu archivieren, die geprüft und für das Deployment bereitgestellt wurde.

```powershell
Get-FileHash -Path ./migration.sql -Algorithm SHA256
```

Mit dem Hash lässt sich die Integrität des Artefakts später vergleichen. Er bestätigt nicht, dass die Anweisungen ausgeführt oder mit COMMIT bestätigt wurden.

## 3. Wir haben nur SQL Server. Prüfen wir den tatsächlichen Zustand

Betrachten wir eine erfasste Migration, nach der ein Administrator unabhängig von der Anwendung einen Index verändert. Die Historientabelle kann unverändert aussehen. Der tatsächliche Datenbankzustand ist aber ein anderer.

In der betreffenden Datenbank können wir die aktuellen Spaltendefinitionen auslesen:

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

Und die Indexdefinitionen einschließlich der Reihenfolge der Schlüsselspalten:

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

Die Beispiele sind reine Leseabfragen und beziehen sich bewusst auf eine einzelne Beispieltabelle. Die Ergebnisse hängen von den Berechtigungen zur Metadatensichtbarkeit ab. Eine fehlende Ergebniszeile bedeutet nicht immer, dass das Objekt fehlt. Dies ist kein vollständiger Schemaextraktor.

Wir können prüfen, ob die erwartete Spalte und der erwartete Index vorhanden sind, aber nicht, wer sie wann erstellt hat. Auch `modify_date` aus `sys.objects` löst das Problem nicht. Bei einer Tabelle oder Sicht kann sich dieser Wert unter anderem beim Erstellen oder Ändern eines Indexes ändern.

Mit zwei verlässlichen Schema-Snapshots lässt sich der Zustand vor und nach dem Deployment vergleichen. Die Differenz beschreibt eine Zustandsänderung, aber nicht notwendigerweise deren Urheber, die Reihenfolge der Operationen oder sämtliche DML-Änderungen.

## 4. Historie, Zustand und Ereignisse sind drei Wissensquellen

| Mechanismus | Was er liefert | Einschränkung |
|---|---|---|
| `__EFMigrationsHistory` | Erfasste Kennung und Version | Kein SQL-Text und keine Ausführungszeit |
| Git, SQL-Artefakt, SHA-256 | Was bereitgestellt werden sollte | Kein Ausführungsnachweis |
| Schema-Snapshots / Schema Compare | Objektzustand und Unterschiede | Rekonstruiert nicht die vollständige Reihenfolge der Operationen |
| SQL Server Audit | Ausgewählte auditierte Operationen und Identitäten | Abhängig von Konfiguration, Aufbewahrung und Umfang; ein Ereignis ist kein COMMIT-Nachweis |
| Extended Events | Ausgewählte Ausführungsereignisse, Sitzungen und Zeit | Abhängig von Filtern, Konfiguration und Ereignisverlust |
| DDL-Trigger | Informationen aus `EVENTDATA()` zu unterstützten DDL-Ereignissen | Läuft in der Transaktion; der Eintrag kann zusammen mit der DDL-Operation zurückgerollt werden |

Audit oder Extended Events müssen vor dem Ereignis konfiguriert sein. Sie können rückwirkend keine Nachweise wiederherstellen, die nie aufgezeichnet oder entsprechend der Aufbewahrungsrichtlinie entfernt wurden.

Auf SQL Server 2022 kann man ein Audit für Änderungen an Schema- und Datenbankobjekten in Betracht ziehen, beispielsweise mit den Aktionsgruppen `SCHEMA_OBJECT_CHANGE_GROUP` und `DATABASE_OBJECT_CHANGE_GROUP` sowie einer gezielt konfigurierten XE-Sitzung. Der Umfang muss sich aus den Anforderungen ergeben. Vollständiger SQL-Text oder Parameter können sensible Daten offenlegen. Deshalb müssen Zugriff auf Telemetrie, Erfassungsumfang und Aufbewahrung bewusst konzipiert werden.

## 5. Lässt sich eine bestimmte Änderung einer MigrationId zuordnen?

Das ist ein interessantes Architekturproblem. EF Core erfasst eine Migration normalerweise, nachdem ihre Operationen ausgeführt wurden. Allein der Abschluss einer SQL-Anweisung bedeutet noch nicht, dass die Transaktion bestätigt wurde.

Stellen wir uns vor, dass parallel ein Deployment-Skript läuft, ein DBA einen Index neu aufbaut und ein SQL-Agent-Job Daten ändert. Eine rein zeitliche Korrelation kann unabhängige Operationen fälschlicherweise einer Migration zuordnen.

Auch die Sitzungskennung reicht nicht aus: Verbindungen können wiederverwendet werden. Eine Transaktionskennung ist nützlich, aber Migrationen können einige Anweisungen außerhalb einer Transaktion ausführen, beispielsweise über `migrationBuilder.Sql(..., suppressTransaction: true)`.

Für kontrollierte Deployments empfehle ich daher eine explizite Ausführungskennung, beispielsweise eine von der Pipeline vergebene `DeploymentId`.

```sql
EXEC sys.sp_set_session_context
    @key = N'DeploymentId',
    @value = N'20261227T180000Z-LAB-001';

SELECT SESSION_CONTEXT(N'DeploymentId') AS DeploymentId;
```

Dies illustriert einen Korrelationspunkt, kein fertiges Auditsystem. Die Kennung muss auf jeder relevanten Verbindung gesetzt, bei der Wiederverwendung von Sitzungen korrekt gehandhabt und separat im gewählten Mechanismus zur Beweiserfassung protokolliert werden. Ein Wert in der Sitzung allein archiviert nichts. Jeder Benutzer kann seinen eigenen Sitzungskontext setzen; ohne Kontrolle über die Vergabe ist der Wert nicht verlässlich.

## 6. Ein minimaler Deployment-Vertrag zwischen DBA und .NET-Entwicklung

Vor dem Deployment sollten folgende Punkte abgestimmt werden:

1. Deployment-Kennung, Anwendungsversion, Commit, Migrationskennungen und Hash des freigegebenen Artefakts.
2. Zielinstanz und Zieldatenbank, Migrationszustand und ein Snapshot der erwarteten Objekte vor den Änderungen.
3. Start- und Endzeitpunkt (UTC), Deployment-Konto, Status, Fehler und Transaktionsergebnis, sofern es überprüfbar ist.
4. Nachweise aus Audit/XE und ein Snapshot nach dem Deployment, einschließlich Integritätsprüfung und Validierung zentraler Daten.
5. Ein gesonderter Status für teilweise ausgeführte Deployments oder nicht eindeutig zuordenbare Vorgänge. Solche Fälle dürfen nicht als PASS gekennzeichnet werden.

Bei Datenmigrationen sind außerdem Checkpoints, Zeilenanzahlen und der Abgleich fachlicher Ergebnisse sinnvoll. Eine Schemaänderung allein beweist keinen erfolgreichen Backfill.

## 7. Nächster Schritt: Migration Audit Lab

Eine Idee für ein Experiment: eine isolierte SQL-Server-2022-Datenbank, eine kleine .NET-10-Anwendung mit EF Core 10, zwei Migrationen (Spalte und Index) und eine kontrollierte Änderung außerhalb von EF Core vorbereiten.

Anschließend fünf Szenarien vergleichen: erfolgreiches Deployment, Rollback, Operation außerhalb einer Transaktion, manuelle Schemaänderung und zwei unterschiedliche Deployment-Sitzungen. In jedem Szenario auswerten, welche Schlüsse Migrationshistorie, Audit, XE und Schemavergleich zulassen.

Ein zukünftiger PoC soll feststellen, wann eine Korrelation eindeutig, wann sie wahrscheinlich und wann sie nicht nachweisbar ist. Es handelt sich um den Vorschlag für ein Labor, nicht um Ergebnisse bereits durchgeführter Tests. In Zukunft könnte ein solcher Mechanismus SQLManiak.DBAMonitor ergänzen.

## Zusammenfassung

Die Historientabelle beantwortet die Frage: **Welche Migration hat EF Core als angewendet erfasst?**

Ein DBA muss zusätzlich wissen, was tatsächlich geändert wurde, wann, von wem, wie die Transaktion endete und ob sich die Datenbank aktuell im erwarteten Zustand befindet.

Verzichten wir nicht auf EF-Core-Migrationen. Ergänzen wir sie um einen Prozess, der Nachweise hinterlässt und eine Rekonstruktion des Deployment-Verlaufs ermöglicht.

### Dokumentation

- [Microsoft Learn – Custom Migrations History Table](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/history-table)
- [Microsoft Learn – Applying Migrations](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/applying)
- [Microsoft Learn – Managing Migrations](https://learn.microsoft.com/en-us/ef/core/managing-schemas/migrations/managing)
- [Microsoft Learn – sys.objects](https://learn.microsoft.com/en-us/sql/relational-databases/system-catalog-views/sys-objects-transact-sql?view=sql-server-ver16)
- [Microsoft Learn – SQL Server Audit action groups](https://learn.microsoft.com/en-us/sql/relational-databases/security/auditing/sql-server-audit-action-groups-and-actions?view=sql-server-ver16)
- [Microsoft Learn – Extended Events quickstart](https://learn.microsoft.com/en-us/sql/relational-databases/extended-events/quick-start-extended-events-in-sql-server?view=sql-server-ver16)
- [Microsoft Learn – sp_set_session_context](https://learn.microsoft.com/en-us/sql/relational-databases/system-stored-procedures/sp-set-session-context-transact-sql?view=sql-server-ver16)
