---
title: "Öffentlicher OpenPGP-Schlüssel"
description: "Meine Signaturen prüfen und Dokumente für mich verschlüsseln."
slug: "openpgp"
draft: false
---

Mit meinem öffentlichen OpenPGP-Zertifikat können Sie meine signierten Dateien prüfen und Dokumente für mich verschlüsseln.

## Zertifikat herunterladen

[SQLManiak-public.asc herunterladen](/keys/SQLManiak-public.asc)

## Fingerabdruck des Hauptschlüssels

```text
5F7EADADCDC14E7F4E5652382B3E8BED5FCC2DDD
```

Bestätigen Sie vor der Nutzung den vollständigen Fingerabdruck über einen unabhängigen, vertrauenswürdigen Kanal, beispielsweise in einem Gespräch mit mir. Der Download von dieser Website allein bestätigt nicht die Identität des Inhabers.

## Zertifikatsdaten

| Eigenschaft | Wert |
|---|---|
| Inhaber | Marcin Pytlik (SQLManiak) |
| Algorithmus | RSA-4096 |
| Gültig bis | 19.11.2029 |
| Signatur | `9165A2C635972474ACA9E80CDB0BD5FE27701F9D` |
| Verschlüsselung | `068B39483A2ED525080C2D4099411351B85CA17B` |

SHA-256 dieser veröffentlichten Dateiversion:

```text
ABE7705D70B9E8B7270771AE4831303B2957F0EB08561C8806621378B7ADEF6F
```

Die Prüfsumme dient der Dateikontrolle und ersetzt keine unabhängige Identitätsprüfung.

## Zertifikat importieren

Wählen Sie in Kleopatra **Importieren**, öffnen Sie die heruntergeladene Datei und prüfen Sie den Fingerabdruck in den Zertifikatsdetails. Vergeben Sie nicht allein aufgrund des Downloads aus dem Internet uneingeschränktes Vertrauen.

```powershell
gpg --show-keys --with-fingerprint --with-subkey-fingerprint SQLManiak-public.asc
gpg --import SQLManiak-public.asc
```

## Signiertes Dokument prüfen

Wenn Sie `Bericht.pdf` und `Bericht.pdf.sig` von mir erhalten, speichern Sie beide im selben Ordner. Wählen Sie in Kleopatra **Entschlüsseln/Überprüfen**, öffnen Sie die Signatur und bei Bedarf das Original. Prüfen Sie die Gültigkeit der Signatur und die Identität des Unterzeichners. Bei einem Fehler gilt das Dokument nicht als verifiziert.

```powershell
gpg --verify Bericht.pdf.sig Bericht.pdf
```

## Vertrauliche Dokumente an mich senden

Wählen Sie in Kleopatra **Signieren/Verschlüsseln**, aktivieren Sie die Verschlüsselung für andere und wählen Sie mein verifiziertes Zertifikat. Deaktivieren Sie die Passwortverschlüsselung. Optional signieren Sie mit Ihrem eigenen Schlüssel und fügen sich selbst als Empfänger hinzu, wenn Sie eine Kopie entschlüsseln möchten. Senden Sie nur die verschlüsselte Datei, nicht das Original.

```powershell
gpg --recipient 5F7EADADCDC14E7F4E5652382B3E8BED5FCC2DDD --output Bericht.pdf.gpg --encrypt Bericht.pdf
```

Eine OpenPGP-Signatur ist weder eine eingebettete PDF-Signatur noch für sich genommen eine qualifizierte elektronische Signatur. Bei Fragen [kontaktieren Sie mich](/de/contact/).
