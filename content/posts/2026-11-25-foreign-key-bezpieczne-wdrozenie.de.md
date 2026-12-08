---
title: "Fremdschlüssel ohne Überraschungen: Beziehungen für vorhandene Daten sicher einführen"
date: 2026-11-25T08:00:00+01:00
slug: "fremdschluessel-sicher-einfuehren"
description: "So ergänzt man einen Fremdschlüssel in einem bestehenden Datenmodell: zuerst verwaiste Datensätze finden, dann referenzielle Integrität erzwingen."
category: "Relationale Renaissance"
tags:
  - SQL Server
  - foreign key
  - schema evolution
  - data quality
  - database DevOps
draft: false
---

# Fremdschlüssel ohne Überraschungen: Beziehungen für vorhandene Daten sicher einführen

Einen Fremdschlüssel zu einer leeren Tabelle hinzuzufügen, ist einfach.

In einem bestehenden System muss zuerst geprüft werden, ob die Daten die neue Regel bereits erfüllen.

## Verwaiste Datensätze finden

```sql
SELECT c.CustomerId
FROM dbo.Orders AS c
LEFT JOIN dbo.Customers AS p
    ON p.CustomerId = c.CustomerId
WHERE p.CustomerId IS NULL;
```

Liefert diese Abfrage Zeilen zurück, wird die Einschränkung die Daten nicht für uns korrigieren.

## Zuerst die Daten bereinigen

Zunächst muss geklärt werden, wofür die verwaisten Datensätze stehen:

- einen historischen Fehler,
- gelöschte übergeordnete Datensätze,
- ein fehlendes Backfill,
- einen zulässigen Geschäftsfall.

## Constraint hinzufügen

```sql
ALTER TABLE dbo.Orders WITH CHECK
ADD CONSTRAINT FK_Orders_Customers
FOREIGN KEY (CustomerId)
REFERENCES dbo.Customers(CustomerId);
```

`WITH CHECK` überprüft die bereits vorhandenen Daten.

## Nicht vertrauenswürdige Constraints

Ein mit `WITH NOCHECK` hinzugefügter Constraint kann existieren, ohne vom Datenbankmodul als vertrauenswürdig eingestuft zu werden.

Status prüfen:

```sql
SELECT
    name,
    is_disabled,
    is_not_trusted
FROM sys.foreign_keys
WHERE parent_object_id = OBJECT_ID(N'dbo.Orders');
```

## Später validieren

Falls die Migration eine Übergangsphase erfordert, können die Daten zunächst bereinigt und anschließend folgende Anweisungen ausgeführt werden:

```sql
ALTER TABLE dbo.Orders WITH CHECK
CHECK CONSTRAINT FK_Orders_Customers;
```

## Performance

Für die Spalte auf der Kindtabellenseite ist normalerweise ein geeigneter Index sinnvoll, insbesondere bei häufigen Joins und beim Löschen übergeordneter Datensätze.

## Fazit

Ein Fremdschlüssel ist nicht nur eine Modelldeklaration. Er belegt, dass die vorhandenen Daten die Beziehung erfüllen.

Zuerst Datenqualität sicherstellen, dann die Regel erzwingen.
