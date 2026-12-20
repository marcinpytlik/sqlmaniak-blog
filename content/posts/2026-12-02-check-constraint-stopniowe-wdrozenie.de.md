---
title: "CHECK Constraint als Migrationsschritt statt einmaliger Sperre"
date: 2026-12-02T08:00:00+01:00
slug: "check-constraint-schrittweise-einfuehrung"
description: "Wie sich neue Regeln zur Datenvalidierung mit einem CHECK-Constraint schrittweise einführen lassen, ohne die bestehende Anwendung zu überraschen."
category: "Relationale Renaissance"
tags:
  - SQL Server
  - CHECK constraint
  - schema evolution
  - data quality
  - deployment
draft: false
---

# CHECK Constraint als Migrationsschritt statt einmaliger Sperre

Eine neue Geschäftsregel wird häufig zuerst im Anwendungscode umgesetzt.

Wenn sie jedoch immer gelten soll, ist es sinnvoll, sie schließlich auch in der Datenbank durchzusetzen.

## Beispiel

`DiscountPercent` muss zwischen 0 und 100 liegen.

```sql
SELECT *
FROM dbo.OrderDiscount
WHERE DiscountPercent < 0
   OR DiscountPercent > 100;
```

Prüfen wir zuerst die vorhandenen Daten.

## Danach die Datenlieferanten korrigieren

Fügen Sie den Constraint nicht hinzu, solange eine aktive Anwendungsversion noch Werte schreibt, die gegen ihn verstoßen.

Zuerst wird Code bereitgestellt, der die neue Regel einhält.

## Constraint hinzufügen

```sql
ALTER TABLE dbo.OrderDiscount WITH CHECK
ADD CONSTRAINT CK_OrderDiscount_Percent
CHECK (DiscountPercent BETWEEN 0 AND 100);
```

## NULL ist eine gesonderte Entscheidung

`CHECK (DiscountPercent BETWEEN 0 AND 100)` bedeutet nicht automatisch `NOT NULL`.

Wenn ein Wert verpflichtend sein soll, ist dafür ein eigener Schritt erforderlich.

## Monitoring vor dem Constraint

Während der Übergangsphase sollte die Anzahl der Datensätze gemessen werden, die gegen die künftige Regel verstoßen.

So lässt sich feststellen, ob die Anwendungen tatsächlich bereit sind.

## Keinen Constraint als Überraschung in Produktion einführen

Ein Constraint sollte eine Regel verbindlich machen, die im laufenden System bereits eingehalten wird.

## Fazit

Der beste Zeitpunkt für das Hinzufügen eines Constraints ist erreicht, wenn sich Daten und Anwendungen bereits so verhalten, als wäre er vorhanden.