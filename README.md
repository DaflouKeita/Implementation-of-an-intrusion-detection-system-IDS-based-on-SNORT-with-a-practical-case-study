# IDS based on SNORT – Practical Case Study

> **Sujet 1 – Cybersécurité** : Mise en place d'un système de détection d'intrusions (IDS) basé sur SNORT avec étude de cas pratique.

---

## Table of Contents

1. [Project Overview](#1-project-overview)
2. [Lab Architecture](#2-lab-architecture)
3. [Repository Structure](#3-repository-structure)
4. [Prerequisites](#4-prerequisites)
5. [Step-by-Step Setup](#5-step-by-step-setup)
   - 5.1 [VM Configuration](#51-vm-configuration)
   - 5.2 [Set up the Target (DVWA)](#52-set-up-the-target-dvwa)
   - 5.3 [Install & Configure SNORT](#53-install--configure-snort)
   - 5.4 [Install & Configure Wazuh Dashboard](#54-install--configure-wazuh-dashboard)
6. [SNORT Rules](#6-snort-rules)
7. [Attack Simulation](#7-attack-simulation)
8. [Expected Alerts & Mitigation](#8-expected-alerts--mitigation)
9. [Deliverables Checklist](#9-deliverables-checklist)
10. [References](#10-references)

---

## 1. Project Overview

This project implements a **Network Intrusion Detection System (NIDS)** using **SNORT 2.9.x** in a three-VM virtualised lab.  
SNORT monitors all traffic flowing through the network, matches it against a set of custom detection rules, and forwards alerts to a **Wazuh** dashboard for visualisation and analysis.

### Objectives

| # | Objective |
|---|-----------|
| 1 | Understand NIDS concepts and SNORT's detection architecture |
| 2 | Install and configure SNORT on a Linux host |
| 3 | Write custom SNORT detection rules |
| 4 | Simulate common attacks (Nmap, SSH brute-force, SQLi, XSS, DoS) |
| 5 | Analyse alerts through a Wazuh dashboard and propose mitigations |

---

## 2. Lab Architecture

```
┌──────────────────────────────────────────────────────────────────────┐
│                         VMware Lab Network                           │
│                    Subnet: 192.168.1.0/24                            │
│                                                                      │
│  ┌─────────────────┐    ┌─────────────────┐    ┌─────────────────┐  │
│  │  Attacker VM    │    │   Target VM     │    │    IDS VM       │  │
│  │  Kali Linux     │    │ Ubuntu + DVWA   │    │ Ubuntu + SNORT  │  │
│  │  192.168.1.100  │    │  192.168.1.10   │    │  192.168.1.20   │  │
│  └────────┬────────┘    └────────┬────────┘    └────────┬────────┘  │
│           │                      │                      │           │
│           └──────────────────────┴──────────────────────┘           │
│                         (bridged / host-only)                        │
│                                                                      │
│  ┌───────────────────────────────────────────┐                      │
│  │   Wazuh Manager (can run on IDS VM)       │                      │
│  │   Web Dashboard: http://192.168.1.20:443  │                      │
│  └───────────────────────────────────────────┘                      │
└──────────────────────────────────────────────────────────────────────┘
```

| VM | OS | Role | IP |
|----|-----|------|----|
| Attacker | Kali Linux 2024.x | Penetration testing | 192.168.1.100 |
| Target | Ubuntu 22.04 LTS | Vulnerable web server (DVWA) | 192.168.1.10 |
| IDS | Ubuntu 22.04 LTS | SNORT + Wazuh agent | 192.168.1.20 |

> **Note:** Adapt the IP addresses to your own VMware configuration.  
> For SNORT to monitor traffic between the Attacker and Target, the IDS VM's network interface must either:
> - Be placed in **promiscuous mode** on a bridged/host-only VMware switch, **or**
> - Use an **inline (NIPS)** deployment where traffic passes through the IDS VM.

---

## 3. Repository Structure

```
.
├── README.md                        ← This file
├── snort/
│   ├── snort.conf                   ← Main SNORT configuration
│   └── local.rules                  ← Custom detection rules
├── scripts/
│   ├── install_snort.sh             ← SNORT installation (IDS VM)
│   ├── setup_dvwa.sh                ← DVWA setup (Target VM)
│   ├── install_wazuh_agent.sh       ← Wazuh agent install (IDS VM)
│   └── simulate_attacks.sh          ← Attack simulation (Attacker VM)
├── dashboard/
│   └── wazuh/
│       ├── ossec.conf               ← Wazuh agent configuration
│       └── custom-snort-rules.xml   ← Wazuh rules for SNORT alerts
└── docs/
    └── alert_analysis.md            ← Alert analysis & mitigation report
```

---

## 4. Prerequisites

### All VMs
- VMware Workstation or VMware Player (version 16+)
- Network adapter set to **Host-Only** or **Bridged** (same segment)

### IDS VM (Ubuntu 22.04 LTS)
```bash
sudo apt-get install -y build-essential libpcap-dev libpcre3-dev \
    libdumbnet-dev bison flex zlib1g-dev liblzma-dev openssl libssl-dev
```

### Attacker VM (Kali Linux)
```bash
sudo apt-get install -y nmap hydra sqlmap nikto hping3 curl
```

---

## 5. Step-by-Step Setup

### 5.1 VM Configuration

1. Create three VMs in VMware using the IPs in the table above.
2. Ensure all three VMs are on the **same virtual network segment**.
3. Enable **promiscuous mode** on the virtual switch used by the IDS VM:
   - VMware Workstation → Edit → Virtual Network Editor → select the network → check "Allow promiscuous mode".
4. On the IDS VM, put the capture interface in promiscuous mode:
   ```bash
   sudo ip link set eth0 promisc on
   ```

### 5.2 Set up the Target (DVWA)

On the **Target VM** (Ubuntu 22.04):

```bash
# Clone this repository
git clone https://github.com/DaflouKeita/Implementation-of-an-intrusion-detection-system-IDS-based-on-SNORT-with-a-practical-case-study.git ids-lab
cd ids-lab

# Run the DVWA setup script
sudo bash scripts/setup_dvwa.sh
```

After the script finishes, open a browser on the Attacker VM and navigate to:
```
http://192.168.1.10/dvwa
```
Log in with `admin` / `password`, click **Create / Reset Database**, then set the Security Level to **Low**.

### 5.3 Install & Configure SNORT

On the **IDS VM** (Ubuntu 22.04):

```bash
# Clone this repository
git clone https://github.com/DaflouKeita/Implementation-of-an-intrusion-detection-system-IDS-based-on-SNORT-with-a-practical-case-study.git ids-lab
cd ids-lab

# Install SNORT (replaces HOME_NET with your lab subnet)
sudo bash scripts/install_snort.sh 192.168.1.0/24 eth0
```

The script will:
- Download and compile DAQ + SNORT
- Create `/etc/snort/` directory structure
- Copy `snort/snort.conf` and `snort/local.rules`
- Create a systemd service
- Run a configuration test

**Verify the installation:**
```bash
snort --version
sudo snort -T -c /etc/snort/snort.conf -i eth0
```

**Start SNORT:**
```bash
sudo systemctl start snort
sudo systemctl status snort

# Tail the live alert log
sudo tail -f /var/log/snort/alert
```

### 5.4 Install & Configure Wazuh Dashboard

#### Option A – Full Wazuh Stack (recommended)

Follow the [official Wazuh quickstart guide](https://documentation.wazuh.com/current/quickstart.html) to deploy the Wazuh manager + indexer + dashboard on a dedicated VM or the IDS VM.

Then install the Wazuh agent on the IDS VM:
```bash
sudo bash scripts/install_wazuh_agent.sh 192.168.1.20
```

Copy the custom Wazuh rules to the manager:
```bash
sudo cp dashboard/wazuh/custom-snort-rules.xml \
    /var/ossec/etc/rules/custom-snort-rules.xml
sudo systemctl restart wazuh-manager
```

Access the dashboard at: `https://192.168.1.20` (default credentials: `admin` / `admin`).

#### Option B – Lightweight Alternative (Kibana / ELK)

If Wazuh is too resource-intensive, use the ELK stack with Filebeat:
1. Install Elasticsearch + Kibana on the IDS VM.
2. Configure Filebeat to ship `/var/log/snort/alert` to Elasticsearch.
3. Create Kibana index patterns and visualisations for SNORT fields.

---

## 6. SNORT Rules

All custom rules are located in [`snort/local.rules`](snort/local.rules).

### Rule Summary

| SID | Category | Description | Priority |
|-----|----------|-------------|----------|
| 1000001 | Recon | Nmap NULL scan | 2 |
| 1000002 | Recon | Nmap FIN scan | 2 |
| 1000003 | Recon | Nmap XMAS scan | 2 |
| 1000004 | Recon | Nmap SYN stealth scan | 2 |
| 1000005 | Recon | Nmap UDP scan | 2 |
| 1000006 | Recon | Nmap OS fingerprint ACK probe | 2 |
| 1000007 | Recon | Nmap version detection banner grab | 2 |
| 1000010 | Brute-force | SSH login brute-force | 1 |
| 1000011 | Brute-force | Hydra SSH tool | 1 |
| 1000012 | Brute-force | Medusa SSH tool | 1 |
| 1000013 | Brute-force | Rapid SSH connections | 1 |
| 1000020 | SQLi | OR 1=1 injection | 1 |
| 1000021 | SQLi | UNION SELECT in URI | 1 |
| 1000022 | SQLi | UNION SELECT in POST body | 1 |
| 1000023 | SQLi | SQL comment sequence | 2 |
| 1000024 | SQLi | Blind time-based attack | 1 |
| 1000025 | SQLi | information_schema enumeration | 2 |
| 1000030 | LFI | Directory traversal `../` | 1 |
| 1000031 | LFI | URL-encoded traversal | 1 |
| 1000032 | LFI | `/etc/passwd` access | 1 |
| 1000033 | LFI | PHP remote file inclusion | 1 |
| 1000040 | XSS | `<script>` tag in URI | 2 |
| 1000041 | XSS | URL-encoded script tag | 2 |
| 1000042 | XSS | Event handler injection | 2 |
| 1000050 | Recon | ICMP echo request | 3 |
| 1000051 | Recon | ICMP ping sweep / flood | 2 |
| 1000060 | Scanner | Nikto web scanner | 2 |
| 1000061 | Scanner | sqlmap | 1 |
| 1000062 | Scanner | dirb / gobuster | 2 |
| 1000063 | Scanner | w3af | 2 |
| 1000064 | Scanner | Suspicious User-Agent | 3 |
| 1000070 | Brute-force | FTP brute-force | 2 |
| 1000080 | Recon | DNS zone transfer (AXFR) | 2 |
| 1000090 | DoS | SYN flood | 1 |
| 1000091 | DoS | UDP flood | 1 |
| 1000092 | DoS | ICMP flood | 1 |
| 1000093 | Policy | Telnet connection | 2 |
| 1000094 | Malware | Netcat reverse shell | 1 |
| 1000095 | Malware | Bash reverse shell | 1 |

### Rule Structure Example

```snort
# Detect Nmap XMAS scan (FIN + PSH + URG flags set)
alert tcp $EXTERNAL_NET any -> $HOME_NET any (
    msg:"SCAN Nmap XMAS scan detected";
    flags:FPU;
    sid:1000003;
    rev:1;
    classtype:attempted-recon;
    priority:2;
)
```

**Rule fields:**
| Field | Description |
|-------|-------------|
| `alert` | Action – log and alert |
| `tcp` | Protocol |
| `$EXTERNAL_NET any` | Source: any external IP, any port |
| `-> $HOME_NET any` | Destination: any protected host, any port |
| `msg:` | Human-readable alert message |
| `flags:FPU` | TCP flags: FIN + PSH + URG (XMAS pattern) |
| `sid:` | Unique rule identifier |
| `classtype:` | Alert category |
| `priority:` | 1 = critical, 2 = high, 3 = medium |

---

## 7. Attack Simulation

Run the simulation script from the **Attacker VM (Kali)**:

```bash
bash simulate_attacks.sh 192.168.1.10 snort@192.168.1.20
```

The script runs the following tests sequentially:

| # | Test | Tool | Expected SNORT Alert |
|---|------|------|----------------------|
| 1 | ICMP ping sweep | `ping` | SID 1000051 |
| 2 | Nmap SYN scan | `nmap -sS` | SID 1000004 |
| 3 | Nmap NULL/FIN/XMAS scans | `nmap -sN/-sF/-sX` | SID 1000001–1000003 |
| 4 | OS & version detection | `nmap -A` | SID 1000006, 1000007 |
| 5 | SSH brute-force | `hydra` | SID 1000010, 1000011 |
| 6 | SQL injection (sqlmap) | `sqlmap` | SID 1000020–1000025, 1000061 |
| 7 | Manual SQLi (curl) | `curl` | SID 1000020–1000022 |
| 8 | Directory traversal / LFI | `curl` | SID 1000030–1000033 |
| 9 | XSS | `curl` | SID 1000040–1000042 |
| 10 | Nikto web scan | `nikto` | SID 1000060 |
| 11 | SYN flood | `hping3` | SID 1000090 |

---

## 8. Expected Alerts & Mitigation

See [`docs/alert_analysis.md`](docs/alert_analysis.md) for the full alert log analysis and mitigation recommendations.

### Summary

| Attack | Detection Method | Mitigation |
|--------|-----------------|------------|
| Nmap scan | TCP flag analysis, sfportscan preprocessor | Rate-limit, firewall, port-knocking |
| SSH brute-force | Connection frequency threshold | Fail2ban, key-only auth, port change |
| SQL injection | URI/body content patterns, PCRE | WAF, parameterised queries, input validation |
| XSS | `<script>` / event-handler patterns | CSP headers, output encoding |
| Directory traversal | `../` pattern matching | Path normalisation, chroot |
| Web scanner | User-Agent header matching | WAF, rate-limiting, CAPTCHA |
| SYN flood | SYN count threshold | SYN cookies, upstream rate-limiting |
| Reverse shell | Payload content matching | Egress filtering, AppArmor/SELinux |

---

## 9. Deliverables Checklist

- [x] Custom SNORT configuration (`snort/snort.conf`)
- [x] Custom detection rules (`snort/local.rules`)
- [x] Installation scripts (`scripts/`)
- [x] Wazuh integration (`dashboard/wazuh/`)
- [x] Attack simulation script (`scripts/simulate_attacks.sh`)
- [x] Alert analysis & mitigation report (`docs/alert_analysis.md`)
- [ ] Screenshots of configurations and alerts *(add to `docs/screenshots/` after lab run)*
- [ ] Word/PDF report *(export from `docs/alert_analysis.md`)*

---

## 10. References

- [SNORT official documentation](https://www.snort.org/documents)
- [SNORT 2.9.x Source Rules](https://www.snort.org/downloads#rules)
- [Wazuh documentation](https://documentation.wazuh.com/)
- [DVWA project (GitHub)](https://github.com/digininja/DVWA)
- [Nmap reference guide](https://nmap.org/book/man.html)
- [OWASP Testing Guide – SQL Injection](https://owasp.org/www-project-web-security-testing-guide/)
- [CVE database](https://cve.mitre.org/)
