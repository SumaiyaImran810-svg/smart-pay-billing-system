# Smart Pay Billing System

A hybrid billing and payment management system built using **8086 Assembly Language (MASM)** and a zero-dependency **Node.js** web server with a browser-based interface. Both applications share and synchronize directly through a single binary data file (`smartpay.dat`).

## Project Overview

Smart Pay demonstrates how low-level systems programming (Assembly Language) can interoperate with modern web technologies without relying on an external database engine. The **Node.js server** encodes and decodes a fixed **2,836-byte little-endian binary format** that matches the exact memory layout of the `smartpay.asm` console program, using revision numbers to prevent conflicting overwrites.

## Features

- **Shared Binary Persistence:** Real-time interoperability between the MASM console app and the web UI via `smartpay.dat` (32-bit little-endian, magic header `SPAY`).
- **Zero-Dependency Backend:** Built strictly with Node.js core modules (`http`, `fs`, `path`)—no `npm install` packages required.
- **Optimistic Concurrency Control:** Tracks a `rev` (revision) counter; returns HTTP `409 Conflict` with the latest state if the console program saved changes first.
- **Product & Transaction Management:** Supports up to **20 products** (ID, 15-char name, price, stock) and **20 transactions** (up to 5 items per transaction, subtotal, discount, tax, final bill, paid amount, refunded amount, Unix timestamp, and status bit flags: `PAID`, `PENDING`, `FAILED`, `REFUNDED`).
- **One-Click Launch:** Includes a Windows batch script (`Start Smart Pay.bat`) for easy startup.

## Tech Stack

- **Core Console Logic:** 8086 Assembly Language (`MASM`)
- **Backend Bridge:** Node.js (native `http`, `fs`, `path` modules)
- **Frontend:** HTML5, CSS3, JavaScript (`index.html`, `style.css`, `app.js`)
- **Data Storage:** Shared binary file (`smartpay.dat`, 2,836 bytes) + backup (`smartpay_backup.dat`)

## Project Structure

```text
coalp/
├── app.js                  # Frontend logic
├── index.html              # Web UI layout
├── package.json            # Node.js configuration
├── README.md               # Project documentation
├── server.js               # Zero-dependency Node.js server & binary codec
├── smartpay.asm            # Main 8086 Assembly source code
├── smartpay.dat            # Shared 2836-byte binary data file
├── smartpay_backup.dat     # Backup data file
├── Start Smart Pay.bat     # Quick launch script for Windows
└── style.css               # UI styling
