---
title: "Inside Kerberos #2 — Skąd AD zna klucz użytkownika?"
date: 2026-12-12T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-tgt-and-cryptography"
description: "Inside Kerberos — mechanizmy uwierzytelniania i praktyka administratora SQL Server, odcinek 2."
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

Gdy administrator ustawia hasło, DC wyprowadza klucze długoterminowe konta. Przy następnym logowaniu klient wykonuje odpowiadające wyprowadzenie z hasła i parametrów przekazanych przez KDC. Nie musi pobierać sekretu z AD.

## Pięć kluczy

| Klucz | Rola |
|---|---|
| Użytkownika | Pre-authentication i ochrona części AS-REP w klasycznym scenariuszu hasłowym |
| krbtgt | Ochrona zaszyfrowanej części TGT |
| Klient–TGS | Uwierzytelniacz TGS-REQ i ochrona odpowiedzi TGS (lub jej podkluczem) |
| Konta usługi SQL | Ochrona zaszyfrowanej części Service Ticket |
| Klient–SQL | Uwierzytelniacz AP-REQ i wzajemne uwierzytelnienie |

```mermaid
flowchart TD
 P[Hasło + salt + parametry] --> S[String-to-Key]
 S --> U[Klucz długoterminowy użytkownika]
 U --> R[Odszyfrowanie części AS-REP]
 R --> K[Klucz sesyjny klient–TGS]
 T[TGT] --> X[Odszyfrowuje wyłącznie uprawniony KDC]
```

Klasyczne AES Kerberos z RFC 3962 używa PBKDF2-HMAC-SHA1 i dodatkowego wyprowadzenia klucza; domyślna liczba iteracji to 4096. Salt zależy od principal i historii konta, dlatego nie należy go zgadywać. NT hash i klucze AES nie są tym samym. AD przechowuje chronione pochodne, m.in. w supplementalCredentials; nie odczytujemy tych sekretów w labie.

Bilet zawiera tożsamość klienta, czas, klucz sesyjny i dane autoryzacyjne, takie jak PAC. Nazwa usługi i typ szyfrowania są również reprezentowane w zewnętrznej strukturze biletu. Klient nie odszyfrowuje zaszyfrowanej części TGT.


![Dwa egzemplarze klucza sesyjnego](/images/inside-kerberos/02-keys.svg)

## Koperta, której nie możesz otworzyć

Wyobraź sobie, że KDC generuje klucz sesyjny S1. Umieszcza S1 w TGT wraz z danymi klienta i okresem ważności, a zaszyfrowaną część biletu zabezpiecza kluczem krbtgt. Drugą kopię S1 dostarcza w chronionej części AS-REP. Klient odzyskuje S1, lecz nie zna klucza krbtgt.

| Pytanie | Odpowiedź |
|---|---|
| Czy klient odszyfruje TGT? | Nie, w normalnym scenariuszu nie posiada klucza krbtgt. |
| Czy może użyć TGT? | Tak, wraz z S1 i świeżym uwierzytelniaczem. |
| Czy sam bilet wystarczy? | Nie, potrzebny jest odpowiadający klucz sesyjny. |

### Dwa rodzaje sekretów

Klucz długoterminowy jest związany z principal i zmienia się np. przy zmianie hasła. Klucz sesyjny jest generowany na potrzeby konkretnego biletu. Nie należy utożsamiać klucza sesyjnego Kerberosa z kluczem sesji TLS. Oba mechanizmy rozwiązują różne problemy.

W AD chronione klucze AES są przechowywane jako dane uzupełniających poświadczeń. W typowej wymianie AES klient uzyskuje parametry salt z KDC, zamiast zakładać, że można je zawsze zrekonstruować z aktualnej nazwy konta. Zmiana nazwy konta nie musi zmieniać istniejącego klucza.

### Rotacja i cache

KVNO pozwala rozróżniać wersje kluczy. Zmiana hasła użytkownika nie zmienia klucza krbtgt, dlatego istniejący TGT nie staje się automatycznie nieczytelny dla KDC. Polityka domenowa i stan konta nadal wpływają na możliwość dalszego użycia. Analogicznie rotacja hasła gMSA wymaga zgodności kluczy usługi i KDC.

### Pytanie kontrolne

Dlaczego klient nie może sam dopisać sobie grupy do TGT? Ponieważ nie posiada klucza chroniącego zaszyfrowaną część biletu, a zmiana naruszyłaby integralność.

## LAB: obserwacja bez eksportowania sekretów

```powershell
klist tgt
klist
Get-ADUser KerberosLabUser -Properties pwdLastSet,msDS-KeyVersionNumber,msDS-SupportedEncryptionTypes |
    Select-Object Name,pwdLastSet,msDS-KeyVersionNumber,msDS-SupportedEncryptionTypes
```

Odczyt AD wymaga modułu ActiveDirectory i odpowiednich praw. Porównaj czas rozpoczęcia, końca i odnowienia biletu, flagi oraz typ szyfrowania. Nie publikuj surowych zrzutów zawierających dane domeny. Domyślna polityka TGT to zwykle 10 godzin ważności i 7 dni odnawiania, ale sprawdź politykę domeny. KVNO zmienia się wraz z rotacją klucza; zmiana hasła nie unieważnia automatycznie każdego istniejącego biletu.

## Wniosek

Klucz sesyjny jest nowym sekretem ustanowionym przez KDC. Klucz długoterminowy chroni bilet lub odpowiedź. Kerberos nie zastępuje TLS dla komunikacji TDS.

Dalej: [SSMS i Service Ticket](/posts/2026-12-19-inside-kerberos-sql-server-authentication/).

Źródła: [RFC 3962](https://www.rfc-editor.org/rfc/rfc3962), [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120), [MS-KILE](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-kile/).

[Materiały laboratoryjne i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos).
