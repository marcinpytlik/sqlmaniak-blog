---
title: "Feature Flags bei Schemaänderungen: Kontrollierter Wechsel zum neuen Datenmodell"
date: 2026-09-23T00:01:00+02:00
slug: "feature-flags-schemaaenderungen"
description: "Wie Feature Flags bei Schemamigrationen eingesetzt werden, um Lese- und Schreibzugriffe schrittweise umzustellen."
category: "Relationale Renaissance"
tags:
  - SQL Server
  - Feature Flags
  - Schemaentwicklung
  - Deployment
  - Datenmigration
draft: false
---

# Feature Flags bei Schemaänderungen: Kontrollierter Wechsel zum neuen Datenmodell

Eine Schemaänderung und die Einführung einer Funktion müssen nicht gleichzeitig stattfinden.

Wir können zuerst eine neue Tabelle hinzufügen, den Code bereitstellen und die Nutzung des neuen Modells erst später für einen Teil des Datenverkehrs aktivieren. Dabei helfen **Feature Flags**.

Ein Flag kann steuern:

- ob aus dem alten oder neuen Modell gelesen wird,
- ob in eine oder zwei Strukturen geschrieben wird,
- ob eine neue Funktion für ausgewählte Benutzer aktiviert wird,
- ob der Anteil des Datenverkehrs schrittweise erhöht wird,
- ob sich der neue Pfad ohne erneutes Deployment schnell deaktivieren lässt.

> Ein Feature Flag trennt den Zeitpunkt des Code-Deployments vom Zeitpunkt der Aktivierung des neuen Verhaltens.

## Beispielszenario

Eine Anwendung migriert von der Spalte `Customers.AddressText` zur Tabelle `CustomerAddresses`.

Wir können drei Flags definieren:

```text
UseNewAddressRead
UseNewAddressWrite
EnableAddressV2
```

Jedes steuert eine andere Phase.

## Nicht ein Flag, sondern getrennte Entscheidungen

Ein einzelnes Flag `NewAddressModel` kann zu allgemein sein. Lese- und Schreibzugriffe bergen unterschiedliche Risiken.

Eine bessere Reihenfolge:

1. im Hintergrund bereits in das neue Modell schreiben,
2. weiterhin aus dem alten Modell lesen,
3. die Ergebnisse beider Lesezugriffe vergleichen,
4. eine kleine Benutzergruppe umstellen,
5. den Anteil erhöhen,
6. Schreibzugriffe auf das alte Modell deaktivieren,
7. die Flags nach Abschluss der Migration entfernen.

## Wo werden Flags gespeichert?

Mögliche Speicherorte:

- ein Feature-Flag-Verwaltungssystem,
- die Anwendungskonfiguration,
- eine Datenbanktabelle,
- Umgebungsvariablen.

Eine einfache Tabelle:

```sql
CREATE TABLE config.FeatureFlags
(
    FeatureName  sysname NOT NULL,
    IsEnabled    bit NOT NULL,
    Percentage   tinyint NULL,
    UpdatedAt    datetime2(0) NOT NULL,
    UpdatedBy    sysname NOT NULL,

    CONSTRAINT PK_FeatureFlags
        PRIMARY KEY (FeatureName),

    CONSTRAINT CK_FeatureFlags_Percentage
        CHECK (Percentage BETWEEN 0 AND 100)
);
```

Die Anwendung sollte diese Tabelle nicht vor jeder Operation ohne Cache abfragen. Auch Verzögerungen bei der Weitergabe von Änderungen müssen berücksichtigt werden.

## Flag für Lesezugriffe

Der Code kann die Datenquelle auswählen:

```text
if UseNewAddressRead:
    read CustomerAddresses
else:
    read Customers.AddressText
```

Während der Testphase ist ein **Shadow Read** die bessere Variante:

1. das Ergebnis für den Benutzer stammt aus dem alten Modell,
2. die Anwendung liest zusätzlich aus dem neuen Modell,
3. sie vergleicht die Ergebnisse,
4. sie protokolliert Unterschiede in der Telemetrie.

Der Benutzer bemerkt keine Änderung, während das Team Nachweise für die Übereinstimmung sammelt.

## Flag für Schreibzugriffe

Mögliche Modi:

```text
LegacyOnly
DualWrite
NewOnly
```

Das ist übersichtlicher als mehrere unabhängige boolesche Werte, aus denen eine unzulässige Kombination entstehen könnte.

Der Modus kann in der Datenbank gespeichert werden:

```sql
CREATE TABLE config.AddressWriteMode
(
    Mode varchar(20) NOT NULL,

    CONSTRAINT CK_AddressWriteMode
        CHECK (Mode IN ('LegacyOnly', 'DualWrite', 'NewOnly'))
);
```

Entscheidend ist, dass der Modus nicht mitten in einer Transaktion wechselt und dass alle Anwendungsinstanzen ihn gleich interpretieren.

## Schrittweise Einführung

Das neue Modell kann aktiviert werden für:

- Mitarbeiter,
- Test-Tenants,
- eine bestimmte Region,
- ausgewählte Kunden,
- einen festgelegten Prozentsatz des Datenverkehrs.

Die Zuordnung muss stabil sein. Derselbe Kunde sollte nicht bei jeder Anfrage zufällig zwischen V1 und V2 wechseln.

Dafür kann ein Hash des Identifikators verwendet werden:

```text
hash(CustomerId) % 100 < Percentage
```

So bleibt die Benutzergruppe bei einem bestimmten Prozentsatz konstant.

## Die Datenbank muss weiterhin kompatibel sein

Ein Feature Flag ersetzt keine sorgfältige Schemagestaltung.

Wenn das Deaktivieren des Flags den alten Pfad wiederherstellen soll, muss das alte Modell weiterhin alle dafür erforderlichen Daten enthalten. Sobald Informationen geschrieben wurden, die nur V2 darstellen kann, ist ein Zurückschalten möglicherweise nicht mehr möglich.

Ein Flag kann Code deaktivieren, aber Daten nicht automatisch zurücksetzen.

## Monitoring

Jede Aktivierung sollte mit Metriken verknüpft sein:

- Anzahl der V1- und V2-Operationen,
- Fehler auf beiden Pfaden,
- Unterschiede bei Shadow Reads,
- Antwortzeiten,
- Anzahl inkonsistenter Datensätze,
- Deadlocks und Blockierungen,
- Rückstand ausstehender Migrationen,
- Nutzung des alten Modells.

Beispieltabelle für Abweichungen:

```sql
CREATE TABLE audit.AddressReadDifferences
(
    DifferenceId bigint IDENTITY(1,1) NOT NULL,
    CustomerId   int NOT NULL,
    LegacyValue  nvarchar(500) NULL,
    NewValue     nvarchar(500) NULL,
    DetectedAt   datetime2(0) NOT NULL,

    CONSTRAINT PK_AddressReadDifferences
        PRIMARY KEY (DifferenceId)
);
```

## Notfallabschaltung

Ein Flag sollte es ermöglichen, den neuen Pfad schnell anzuhalten. Allerdings muss klar sein, was die Deaktivierung genau bedeutet:

- nur Lesezugriffe wechseln zurück zu V1,
- Schreibzugriffe gehen weiterhin nach V2,
- beide Richtungen werden angehalten,
- eine Warteschlange muss geleert werden,
- V2-Daten müssen zurücksynchronisiert werden.

Ohne diese Definition kann ein „Kill Switch“ noch größere Inkonsistenzen verursachen.

## Technische Schulden durch Flags

Temporäre Flags sollten entfernt werden.

Jedes zurückgelassene Flag:

- erhöht die Anzahl der Codepfade,
- erschwert Tests,
- macht die Fehlersuche schwieriger,
- kann zu Kombinationen führen, die niemand vorhergesehen hat.

Bewährt hat sich, für jedes Flag Folgendes festzuhalten:

- Verantwortlicher,
- Zweck,
- Erstellungsdatum,
- Bedingung für die Entfernung,
- maximale Lebensdauer.

## Wann ist das sinnvoll?

Feature Flags eignen sich, wenn:

- wir den Datenverkehr schrittweise erhöhen möchten,
- neuer Code zunächst inaktiv bereitgestellt werden kann,
- wir eine Funktion schnell deaktivieren müssen,
- wir Shadow Reads durchführen möchten,
- die Migration mehrere Anwendungsinstanzen umfasst.

## Wann ist Vorsicht geboten?

- das alte Modell kann neue Daten nicht darstellen,
- Schreibzugriffe sind über mehrere Systeme verteilt,
- Flags werden nicht konsistent weitergegeben,
- vergleichendes Monitoring fehlt,
- das Team entfernt Flags nach der Migration nicht.

## Zusammenfassung

Ein Feature Flag ermöglicht es, das Tempo des Übergangs zu einem neuen Schema zu steuern. Die grundlegenden Regeln bleiben jedoch unverändert:

- das Schema muss kompatibel bleiben,
- Daten müssen migriert werden,
- Schreibzugriffe müssen konsistent sein,
- Ergebnisse müssen verglichen werden,
- das alte Modell muss schließlich entfernt werden.

Ein Flag ist kein Migrationsplan. Es ist ein Werkzeug, mit dem sich dieser Plan schrittweise und ohne erneutes Deployment der Anwendung umsetzen lässt.
