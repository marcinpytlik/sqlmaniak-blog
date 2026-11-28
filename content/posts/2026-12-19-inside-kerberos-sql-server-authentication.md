---
title: "Inside Kerberos #3 — Od Connect w SSMS do Service Ticket"
date: 2026-12-19T08:00:00+01:00
draft: false
translationKey: "inside-kerberos-sql-server-authentication"
description: "Inside Kerberos — mechanizmy uwierzytelniania i praktyka administratora SQL Server, odcinek 3."
categories: ["Inside Kerberos", "SQL Server"]
tags: ["Kerberos", "Active Directory", "SQL Server 2022"]
---

Użytkownik ma TGT. W SSMS wybiera Windows Authentication i tcp:SQLA.firma.pl,1313. Sterownik i SSPI ustalają docelową tożsamość usługi, zwykle MSSQLSvc/SQLA.firma.pl:1313. DNS rozwiązuje adres, SPN identyfikuje usługę. Jeżeli odpowiedni bilet jest już w cache, nie trzeba ponownie pytać KDC.

```mermaid
sequenceDiagram
 participant C as SSMS / SSPI
 participant K as KDC
 participant A as SQL A / SSPI
 C->>K: TGS-REQ (TGT + authenticator + SPN)
 K-->>C: TGS-REP (bilet A + klucz sesyjny)
 C->>A: AP-REQ (bilet A + authenticator)
 A-->>C: AP-REP (gdy wymagane wzajemne uwierzytelnienie)
 Note over A: Autoryzacja SQL
```

KDC odnajduje obiekt AD posiadający SPN, szyfruje część biletu kluczem jego konta i dostarcza klucz sesyjny klientowi w chronionej części odpowiedzi. Windows na SQL A dysponuje poświadczeniami konta usługi; dla gMSA zarządzane hasło pobiera uprawniony host. Silnik nie musi znać hasła użytkownika.


![Od SSMS do SQL Server](/images/inside-kerberos/03-service-ticket.svg)

## Co dokładnie robi SPN?

SPN jest nazwą usługi przypisaną do principal w AD, nie adresem routingu. DNS pomaga dotrzeć do hosta, SPN pozwala KDC wybrać klucz. Dla TCP typowy SPN to MSSQLSvc/FQDN:port. Alias DNS może zmienić nazwę, której użyje sterownik; sprawdź faktycznie żądany SPN zamiast zakładać, że każda nazwa daje ten sam bilet.

### Kto ma klucz SQL?

KDC posiada materiał kryptograficzny konta gMSA_SQL01$. Uprawniony host obsługuje zarządzane hasło gMSA i Windows może wykorzystać odpowiedni klucz w kontekście usługi. SSMS nie dostaje tego klucza. Dostaje bilet do A oraz osobny klucz sesyjny klient–A. Windows na A odszyfrowuje bilet i odzyskuje tę samą wartość sesyjną. Authenticator potwierdza jej posiadanie.

Jeśli SPN przypisano omyłkowo do innego konta, KDC może wydać bilet, którego prawdziwa usługa nie potrafi zaakceptować. To inna sytuacja niż brak SPN. Nie każda awaria negocjacji prowadzi do NTLM; możliwy jest błąd połączenia.

### FCI i failover

W FCI principal usługi musi odpowiadać nazwie wirtualnej instancji i kontu uruchomieniowemu, a nie bieżącemu węzłowi. Po przełączeniu nazwa wirtualna i konto pozostają takie same. Sprawdź również DNS, dostępność portu, stan zasobów klastra i certyfikat. Sam Kerberos nie zapewnia ponownego połączenia po failover.

### Always On Availability Groups (AG) — SPN listenera

W przypadku grup dostępności (Availability Groups, AG) klient zwykle łączy się z listenerem, a nie bezpośrednio z instancją hostującą replikę podstawową. Dla klasycznego listenera opartego na wirtualnej nazwie sieciowej (Virtual Network Name, VNN) i TCP 1313 przykładowy SPN (Service Principal Name) to `MSSQLSvc/AGLISTENER.firma.pl:1313`.

| Architektura | Nazwa docelowa w przykładzie SPN |
|---|---|
| Instancja samodzielna | MSSQLSvc/SQLA.firma.pl:1313 |
| Failover Cluster Instance (FCI) | MSSQLSvc/SQLFCI01.firma.pl:1313 |
| Availability Group (AG) | MSSQLSvc/AGLISTENER.firma.pl:1313 |

W FCI przełączana jest instancja między węzłami, natomiast w AG zmieniają się role replik hostowanych przez osobne instancje. Aby Kerberos dla listenera działał niezależnie od tego, która replika obsługuje połączenie, zgodnie z zaleceniami Microsoft instancje hostujące repliki AG powinny działać pod tym samym kontem usługi SQL Server. W tym dodatkowym przykładzie jest to `FIRMA\gMSA_SQLAG$` (group Managed Service Account). Nie jest to zmiana podstawowego laboratorium Double Hop, w którym A i B mają odrębne konta.

![Listener AG i wspólna tożsamość usługi](/images/inside-kerberos/03-ag-listener.svg)

Najpierw sprawdź właściciela SPN. Rejestrację wykonuje uprawniony administrator AD wyłącznie po potwierdzeniu właściwego wspólnego konta i braku kolizji:

```powershell
setspn -Q MSSQLSvc/AGLISTENER.firma.pl:1313
# Tylko gdy SPN brakuje i zweryfikowano konto:
setspn -S MSSQLSvc/AGLISTENER.firma.pl:1313 'FIRMA\gMSA_SQLAG$'
```

Nie rejestruj tego samego SPN na kilku różnych kontach ani na obiekcie komputera listenera zamiast na właściwym koncie usługi SQL. SPN dla komunikacji między replikami przez endpoint mirroring jest odrębnym zagadnieniem od SPN dla połączeń klienckich przez listener.

### MultiSubnetFailover — transport to nie uwierzytelnianie

W klastrze Windows Server Failover Clustering (WSFC) zasób nazwy listenera może mieć ustawienie `RegisterAllProvidersIP=1`. Wówczas DNS może zwracać adresy IP listenera z wielu podsieci, również nieaktywne. Wspierany sterownik z `MultiSubnetFailover=True` optymalizuje zestawianie połączenia TCP, podejmując próby równolegle. Bez tej opcji sposób prób zależy od sterownika (np. trybu TNIR); starszy klient może próbować adresów kolejno. Przy `RegisterAllProvidersIP=0` rejestrowany jest aktywny adres, a czas aktualizacji i cache DNS (HostRecordTTL) może wpłynąć na ponowne połączenie.

![MultiSubnetFailover i niezmienny SPN](/images/inside-kerberos/03-multisubnet.svg)

Przykład dla Microsoft.Data.SqlClient, zakładając istniejącą bazę AG i poprawny zaufany certyfikat:

```text
Server=tcp:AGLISTENER.firma.pl,1313;Database=KerberosLab;Integrated Security=True;Encrypt=True;TrustServerCertificate=False;MultiSubnetFailover=True;
```

Opcja nie zmienia rekordów DNS, nie przyznaje delegacji, nie wymusza Kerberosa i nie zmienia oczekiwanego SPN dla tego samego listenera i portu. Odpowiada za transport TCP, nie za negocjację SSPI. Microsoft zaleca ją również dla wspieranych połączeń do FCI i listenerów w jednej podsieci. Po failover aplikacja musi ustanowić nowe połączenie; poprawny SPN nie zapewnia automatycznego odtworzenia przerwanej transakcji.

Źródła: [Łączność klienta i listenery AG](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/listeners-client-connectivity-application-failover), [Konfiguracja listenera i DNS](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/create-or-configure-an-availability-group-listener-sql-server), [Wymagania AG](https://learn.microsoft.com/en-us/sql/database-engine/availability-groups/windows/prereqs-restrictions-recommendations-always-on-availability).

### Pytanie kontrolne

Czy klist get potwierdza działanie SQL Servera? Nie. Potwierdza możliwość uzyskania biletu. Dopiero rzeczywiste połączenie z auth_scheme=KERBEROS potwierdza zastosowanie protokołu przez daną sesję.

## LAB

```powershell
setspn -Q MSSQLSvc/SQLA.firma.pl:1313
setspn -Q MSSQLSvc/SQLB.firma.pl:1313
klist get MSSQLSvc/SQLA.firma.pl:1313
klist
Test-NetConnection SQLA.firma.pl -Port 1313
```

Na SQL A, ze zdalnego SSMS:

```sql
SELECT ORIGINAL_LOGIN() AS LoginName, auth_scheme, net_transport,
       encrypt_option, local_tcp_port
FROM sys.dm_exec_connections WHERE session_id = @@SPID;
```

Oczekuj KERBEROS, TCP i 1313. Odczyt DMV może wymagać odpowiedniego uprawnienia. Sam sukces klist get nie dowodzi, że SQL odszyfruje bilet ani że klient użył Kerberosa w połączeniu.

Administrator może zarejestrować brakujący SPN po potwierdzeniu konta usługi i braku kolizji (wyłącznie lab):

```powershell
setspn -S MSSQLSvc/SQLA.firma.pl:1313 'FIRMA\gMSA_SQL01$'
```

Nie przenoś istniejących SPN bez analizy właściciela. Dla FCI użyj VNN, portu instancji i właściwego konta usługi. Port 88 służy do Kerberosa; 135 nie jest wymaganym etapem standardowego połączenia TCP SQL.

## Wniosek

Kerberos uwierzytelnia użytkownika i usługę, ale nie rozstrzyga o prawach SQL. TLS chroni transport TDS niezależnie.

Dalej: [autoryzacja](/posts/2026-12-26-inside-kerberos-sql-server-authorization/).

Źródło: [Rejestracja SPN SQL Server](https://learn.microsoft.com/en-us/sql/database-engine/configure-windows/register-a-service-principal-name-for-kerberos-connections).

[Materiały laboratoryjne i skrypty](https://github.com/marcinpytlik/SQLManiak/tree/docs/inside-kerberos-series/labs/InsideKerberos).
