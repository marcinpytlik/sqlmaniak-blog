---
title: "Inside Kerberos #6 — Diagnostyka bez zgadywania"
date: 2027-01-09T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-troubleshooting"
description: "Inside Kerberos — mechanizmy uwierzytelniania i praktyka administratora SQL Server, odcinek 6."
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

ANONYMOUS LOGON nie jest diagnozą. Rozdziel problemy DNS/TCP/TLS, SPN, uwierzytelnienie pierwszego połączenia (Hop 1), delegację, mapowanie Linked Server i autoryzację docelową.

```mermaid
flowchart TD
 A[DNS / TCP / TLS] --> B{Hop 1 KERBEROS?}
 B -->|Nie| C[SPN / nazwa / konto / KDC]
 B -->|Tak| D{Tożsamość na B zgodna?}
 D -->|Nie| E[KCD / evidence ticket / mapowania]
 D -->|Tak| F[Uprawnienia SQL B i baza]
```

![Diagnostyka warstwa po warstwie](/images/inside-kerberos/06-diagnostics.svg)

## Incydent: pierwszy Hop działa, drugi nie

Nie zaczynaj od modyfikacji delegacji. Zapisz czas, nazwę klienta, docelową nazwę połączenia, port, tożsamość i dokładny komunikat. Ustal, czy błąd występuje na A czy B. Błąd transportu nie jest błędem Kerberosa, a 18456 nie musi oznaczać problemu SPN.

### Macierz dowodów

| Test | Co potwierdza | Czego nie potwierdza |
|---|---|---|
| Test-NetConnection | Dostępność TCP | TLS, Kerberos, uprawnienia |
| setspn -Q | Rejestrację SPN | Dostępność klucza na usłudze |
| klist get | Wydanie biletu | Akceptację przez SQL |
| auth_scheme na A | Protokół pierwszej sesji | Delegację na B |
| ORIGINAL_LOGIN na B | Tożsamość zdalnej sesji | Samodzielnie nie potwierdza metody uwierzytelniania |

Test dostępności B wykonany na kliencie nie zastępuje testu z hosta A. W przypadku FCI sprawdzaj rzeczywisty aktywny węzeł oraz nazwę wirtualną. Przy SSIS ustal tożsamość procesu wykonawczego, nie tylko właściciela joba.

### Zbieranie dowodów i zakończenie

Porównaj stan przed i po jednej kontrolowanej zmianie. Jeśli błąd znika po odświeżeniu cache, nie oznacza to automatycznie, że znaleziono pierwotną przyczynę. Zapisz konfigurację, wynik i ograniczenia testu. Unikaj restartów, masowego czyszczenia biletów i zmian SPN na produkcji bez uzgodnionego okna.

### Pytanie kontrolne

Czy KERBEROS na A i ANONYMOUS LOGON na B dowodzą braku KCD? Nie. To wskazówka dotycząca drugiego połączenia (Hop 2); sprawdź mapowania, flagi biletu, ograniczenia użytkownika i rzeczywiście żądany SPN.

## Kolejność diagnostyki

1. Zweryfikuj FQDN, port i certyfikat, bez wyłączania TLS.
2. Zweryfikuj właściciela SPN i duplikaty. Dla FCI używaj VNN, dla AG nazwy listenera. MultiSubnetFailover optymalizuje połączenia TCP i nie ustanawia delegacji.
3. Sprawdź auth_scheme z rzeczywiście zdalnej stacji.
4. Sprawdź mapowania Linked Server i konto usługi źródłowej.
5. Sprawdź dozwolony SPN, forwardable i ograniczenia użytkownika; sprawdź logi KDC.
6. Sprawdź login i prawa na B.

```powershell
Resolve-DnsName SQLA.firma.pl
Resolve-DnsName SQLB.firma.pl
Test-NetConnection SQLA.firma.pl -Port 1313
Test-NetConnection SQLB.firma.pl -Port 1313
setspn -Q MSSQLSvc/SQLA.firma.pl:1313
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
klist
```

Na A (administrator):

```sql
SELECT servicename, service_account FROM sys.dm_server_services;
SELECT name, provider, data_source, is_data_access_enabled
FROM sys.servers WHERE is_linked=1;
SELECT s.name, l.local_principal_id, l.uses_self_credential, l.remote_name
FROM sys.linked_logins l JOIN sys.servers s ON s.server_id=l.server_id;
SELECT auth_scheme, net_transport, COUNT_BIG(*) AS Connections
FROM sys.dm_exec_connections GROUP BY auth_scheme, net_transport;
```

DMV wymagają odpowiednich uprawnień; SQL 2022 wprowadza m.in. VIEW SERVER PERFORMANCE STATE dla sys.dm_exec_connections i VIEW SERVER SECURITY STATE dla sys.dm_server_services. Nie udostępniaj raportów z nazwami i topologią produkcji publicznie.

| Objaw | Hipoteza i następny krok |
|---|---|
| NTLM na A | SPN, nazwa docelowa, cache, negocjacja |
| Cannot generate SSPI context | DNS, SPN, konto i dostępność KDC |
| KRB_AP_ERR_MODIFIED | Właściciel SPN, niezgodność kluczy, błędna nazwa |
| ANONYMOUS LOGON na B | Delegacja lub mapowanie; sprawdź rzeczywisty kontekst |
| 18456 z nazwą użytkownika | Sprawdź numer stanu (State) i opis błędu w dzienniku błędów SQL Servera (Error Log) oraz efektywne uprawnienia |
| Błąd certyfikatu | TLS i zaufanie, nie naprawiaj przez zmianę SPN |

## FCI, Availability Groups i MultiSubnetFailover

Dla FCI sprawdzaj SPN wirtualnej nazwy instancji, a dla grupy dostępności (Availability Group, AG) — SPN listenera. W poniższym dodatkowym scenariuszu obie repliki AG korzystają z konta `FIRMA\gMSA_SQLAG$`. Nie zastępuje on podstawowego laboratorium A/B.

```powershell
Resolve-DnsName AGLISTENER.firma.pl -Type A
setspn -Q MSSQLSvc/AGLISTENER.firma.pl:1313
klist get MSSQLSvc/AGLISTENER.firma.pl:1313
# Sprawdź każdy zwrócony adres, nie tylko pierwszy wybrany przez system:
Resolve-DnsName AGLISTENER.firma.pl -Type A |
    Where-Object IPAddress |
    ForEach-Object { Test-NetConnection -ComputerName $_.IPAddress -Port 1313 }
```

Oczekiwany właściciel SPN to wspólne konto usługi SQL replik, nie obiekt listenera w AD. Pobranie biletu nie potwierdza jeszcze, że usługa go zaakceptuje. Niedostępny adres listenera w nieaktywnej podsieci nie musi oznaczać awarii całego AG.

Na węźle klastra, z odpowiednimi uprawnieniami i modułem FailoverClusters, sprawdź ustawienia właściwego zasobu nazwy sieciowej (podstaw jego rzeczywistą nazwę):

```powershell
Get-ClusterResource | Where-Object ResourceType -eq 'Network Name' |
    Select-Object Name, OwnerGroup, State
# Przykładowa nazwa: AG_NazwaGrupy_NazwaListenera (np. AG_Sales_AGLISTENER).
# Format może się różnić; skopiuj rzeczywistą wartość Name z powyższej listy.
Get-ClusterResource -Name '<nazwa zasobu listenera>' |
    Get-ClusterParameter |
    Where-Object Name -in 'RegisterAllProvidersIP','HostRecordTTL'
```

Nie zmieniaj tych parametrów podczas diagnostyki bez analizy wpływu na klientów. `RegisterAllProvidersIP=1` pozwala publikować wszystkie adresy listenera; wspierany klient z `MultiSubnetFailover=True` może szybciej znaleźć dostępny adres. Ustawienie nie naprawia nieprawidłowego SPN, błędu certyfikatu TLS, braku delegacji ani uprawnień SQL.

Połącz się zdalnie przez listener przed i po kontrolowanym failover w labie, za każdym razem w nowym połączeniu, i porównaj:

```sql
SELECT SERVERPROPERTY('ServerName') AS InstanceName,
       ORIGINAL_LOGIN() AS LoginName,
       CONNECTIONPROPERTY('auth_scheme') AS AuthScheme,
       CONNECTIONPROPERTY('net_transport') AS Transport,
       CONNECTIONPROPERTY('local_tcp_port') AS LocalPort,
       CONNECTIONPROPERTY('local_net_address') AS LocalAddress;
```

| Obserwacja | Interpretacja / następny krok |
|---|---|
| Zmienia się instancja, nadal KERBEROS | Oczekiwany wynik po zmianie repliki podstawowej |
| Połączenie TCP opóźnione, DNS zwraca kilka IP | Sprawdź obsługę MultiSubnetFailover przez sterownik, RegisterAllProvidersIP i sieć |
| Kerberos działa tylko przed failover | Porównaj konta usługowe replik, SPN, certyfikaty i kontekst klienta |
| Hop 1 działa, Hop 2 przez listener nie | Sprawdź delegację do rzeczywiście żądanego SPN listenera i mapowania; opcja MultiSubnetFailover nie jest rozwiązaniem KCD |

Jeśli Linked Server wskazuje listener, sprawdź ustawienia dostawcy MSOLEDBSQL zgodnie z jego wersją (np. `MultiSubnetFailover=Yes` w ciągu właściwości dostawcy), niezależnie od ustawień połączenia klienta z SQL A. Test przed/po failover ma być testem odrębnych fizycznych połączeń, nie wyłącznie ponownym wykonaniem zapytania w tej samej sesji. Wyniki są oczekiwane, nie zmierzone.

Źródła: [Łączność klienta AG](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/listeners-client-connectivity-application-failover), [Obsługa HA przez OLE DB Driver](https://learn.microsoft.com/en-us/sql/connect/oledb/features/oledb-driver-for-sql-server-support-for-high-availability-disaster-recovery), [Konfiguracja listenera](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/create-or-configure-an-availability-group-listener-sql-server).

## SSIS

Ustal, czy pakiet działa jako użytkownik interaktywny, konto SQL Agent, proxy czy konto wykonawcze SSIS. Dostęp do źródła jako własna tożsamość procesu jest czym innym niż delegacja użytkownika. Proxy nie jest automatycznym rozwiązaniem Double Hop. Dla źródła innego niż SQL sprawdź faktycznie używany protokół i SPN tego źródła.

## Dowody

Na DC zdarzenia 4768, 4769, 4771 (przy odpowiednim audycie); na SQL Serverze — dziennik błędów (Error Log) i DMV; na kliencie klist. Koreluj po czasie i tożsamości, nie zakładaj jednego zdarzenia 4769 na każde zapytanie. Cache i pooling wpływają na liczbę żądań. Nie wykonuj klist purge w sesji usługowej produkcji.

Źródła: [Cannot generate SSPI context](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/connect/cannot-generate-sspi-context-error), [SPN SQL Server](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/register-a-service-principal-name-for-kerberos-connections).

[Materiały laboratoryjne i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos).
