---
title: "Inside Kerberos #1 — Co dzieje się po wpisaniu hasła?"
date: 2026-12-05T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-domain-logon"
description: "Inside Kerberos — mechanizmy uwierzytelniania i praktyka administratora SQL Server, odcinek 1."
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

Wyobraź sobie, że uruchamiasz DEWELOPER, wpisujesz FIRMA\KerberosLabUser i hasło. Zanim otworzysz SSMS, Windows ustanawia sesję logowania. W typowym scenariuszu online hasło nie jest wysyłane do KDC w komunikacie Kerberos.

## Od ekranu logowania do TGT

Credential Provider i mechanizmy logowania przekazują poświadczenia do LSA. DC Locator wykorzystuje DNS i mechanizmy lokalizacji kontrolera domeny. Kerberos może najpierw otrzymać KDC_ERR_PREAUTH_REQUIRED wraz z informacją o typie szyfrowania i salt. Klient wyprowadza klucz z hasła i zabezpiecza znacznik czasu (PA-ENC-TIMESTAMP). KDC posiada odpowiadający mu klucz, utworzony przy ustawieniu hasła; weryfikuje integralność, czas i ograniczenia konta.

```mermaid
sequenceDiagram
 participant C as Windows / LSASS
 participant K as DC01 / KDC
 C->>K: AS-REQ (opcjonalne pierwsze żądanie)
 K-->>C: PREAUTH_REQUIRED (jeśli potrzebne)
 C->>K: AS-REQ + zaszyfrowany timestamp
 K-->>C: AS-REP (TGT + zaszyfrowana część odpowiedzi)
 Note over C: TGT i klucz sesyjny w cache
```

KDC wystawia TGT zaszyfrowany kluczem krbtgt. Klucz sesyjny klient–TGS występuje w bilecie oraz w osobnej części odpowiedzi dostępnej klientowi. Windows ustanawia token i sprawdza lokalne prawa logowania. Sam bilet nie gwarantuje prawa logowania interaktywnego.


![Od hasła do TGT](/images/inside-kerberos/01-logon.svg)

## Zajrzyjmy pod maskę logowania

Rozróżnij trzy momenty: podanie poświadczeń, uwierzytelnienie domenowe oraz utworzenie lokalnej sesji Windows. To nie jest jedna operacja. Credential Provider zbiera dane, lecz to pakiet uwierzytelniania w LSA realizuje protokół. Przy klasycznym logowaniu online Kerberos potrzebuje nazwy principal, właściwego realm i osiągalnego KDC.

### Skąd kontroler zna sekret?

Kiedy ustawiono hasło użytkownika, AD utworzyło jego długoterminowe klucze. Dziś klient odtwarza odpowiadający klucz z wpisanego hasła. KDC nie musi porównywać dwóch jawnych haseł. Weryfikuje kryptograficzny dowód posiadania klucza. Zaszyfrowany timestamp jest takim dowodem w klasycznym scenariuszu PA-ENC-TIMESTAMP; nie jest jedyną możliwą metodą pre-authentication.

Jeżeli klient nie zna jeszcze parametrów, KDC może zwrócić PREAUTH_REQUIRED. To element negocjacji, nie dowód błędnego hasła. PREAUTH_FAILED to inny wynik. Odróżnij też problem czasu od problemu sekretu.

### Co pojawia się na stacji?

TGT jest przeznaczony dla TGS, a nie dla lokalnego Windows ani SQL Servera. Klient otrzymuje osobno klucz sesyjny klient–TGS. TGT i klucz są związane z sesją logowania. Token dostępu Windows zawiera informacje potrzebne do lokalnej autoryzacji; nie jest kopią biletu.

Przykład: użytkownik może zostać uwierzytelniony przez domenę, lecz nie mieć prawa logowania interaktywnego na konkretnym serwerze. Tak samo w dalszych odcinkach SQL może odmówić dostępu mimo poprawnego Kerberosa.

### Pytanie kontrolne

Czy brak nowego zdarzenia 4768 oznacza, że użytkownik nie ma TGT? Nie: bilet mógł istnieć wcześniej, zostać wystawiony przez inny DC albo audyt nie obejmuje zdarzenia. Weryfikuj cache i zakres czasowy.

## LAB

Na stacji domenowej, w zwykłej sesji testowej:

```powershell
whoami /user
whoami /groups
nltest /dsgetdc:firma.pl
Resolve-DnsName -Type SRV _kerberos._tcp.firma.pl
klist tgt
klist
w32tm /query /status
```

Na DC, przy włączonym audycie Kerberos i uprawnieniu do odczytu Security:

```powershell
Get-WinEvent -FilterHashtable @{LogName='Security'; Id=4768,4771; StartTime=(Get-Date).AddMinutes(-15)} -MaxEvents 30
```

Oczekuj TGT dla krbtgt/FIRMA.PL, jeśli logowanie rzeczywiście korzystało z Kerberosa. 4768 wskazuje żądanie TGT, 4771 niepowodzenie pre-authentication. Nie wywołuj serii błędnych logowań, aby uniknąć blokad.

## Interpretacja i mity

Logowanie offline może używać zapisanych poświadczeń bez nowego TGT. Windows Hello, smart card i FAST mogą zmienić szczegóły wymiany; opis dotyczy klasycznego logowania hasłem. TGT nie jest tokenem dostępu Windows ani biletem SQL.

Dalej: [klucze i kryptografia](/posts/2026-12-12-inside-kerberos-tgt-and-cryptography/).

Źródła: [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120), [Microsoft Kerberos](https://learn.microsoft.com/en-us/windows-server/security/kerberos/kerberos-authentication-overview).

[Materiały laboratoryjne i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos).
