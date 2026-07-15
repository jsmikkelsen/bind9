# Bind9 Auto-Installer & Zone Configurator

Et simpelt og effektivt Bash-script til automatisk at installere, konfigurere og opsætte **Bind9 DNS-server** på Debian og Ubuntu. 

Scriptet automatiserer hele processen: Det installerer de nødvendige pakker, konfigurerer forwarders, genererer en sikker TSIG-nøgle, opsætter både forward- og reverse-zoner (baseret på maskinens lokale IP), og sørger for korrekte filrettigheder.

## 🚀 Funktioner

- **Automatisk Distro-detektion:** Understøtter Debian (både ældre og nyere versioner) samt Ubuntu.
- **Dynamisk IP-opsætning:** Finder selv maskinens primære IP-adresse og opsætter zonerne ud fra den.
- **Automatisk Reverse DNS:** Genererer automatisk den korrekte reverse zone (`in-addr.arpa`) for et `/24` netværk.
- **Sikker TSIG-nøgle:** Genererer automatisk en unik base64-kodet hmac-md5 nøgle til dynamiske opdateringer.
- **Færdigkonfigureret Forwarding:** Sætter Google DNS (`8.8.8.8` og `8.8.4.4`) som standard forwarders.

---

## 🛠️ Forudsætninger

Før du kører scriptet, skal du sikre dig:
1. At du kører på en **Ubuntu** eller **Debian** maskine.
2. At du har **root/sudo**-rettigheder på systemet.
3. At maskinen har en aktiv netværksforbindelse (bruges til at hente pakker samt detektere lokal IP via en rute til `8.8.8.8`).

---

## 💻 Installation og brug

### 1. Hent scriptet og gør det eksekverbart
Først skal du hente eller oprette scriptet på din server og give det de nødvendige rettigheder:

```bash
chmod +x bind9-install.sh
