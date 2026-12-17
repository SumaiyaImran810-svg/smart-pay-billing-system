/* ====================================================================
   SMART PAY - local server (no extra packages needed, only Node.js)

   What it does
     1. Shows the website  ->  http://localhost:3000
     2. Reads / writes the shared data file  smartpay.dat
        (the MASM program smartpay.asm reads / writes the SAME file)

   Usage
     node server.js                       (data file next to server.js)
     node server.js "C:\SmartPay\smartpay.dat"   (your own path)

   File layout (all numbers are 32-bit little-endian, same as the assembly):
     0    magic 'SPAY' | 4 revision | 8 productCount | 12 txCount
     16   prodId[20]  prodPrice[20]  prodStock[20]
     256  txItemCnt[20]
     336  txItemId[100] txItemPrice[100] txItemQty[100] txItemLine[100]
     1936 txSub txDisc txTax txFinal txPaid txRefunded txTime   (20 each)
     2496 prodName[20] x 16 bytes (text, 0 terminated)
     2816 txStatus[20] bytes   (bit0 PAID, bit1 PENDING, bit2 FAILED, bit3 REFUNDED)
     total 2836 bytes
   ==================================================================== */
'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');

const PORT = Number(process.env.PORT) || 3000;
const DATA_FILE = path.resolve(process.argv[2] || path.join(__dirname, 'smartpay.dat'));

const MAGIC = 0x53504159;
const MAXPROD = 20, MAXTX = 20, MAXITEMS = 5;
const DBSIZE = 2836;

/* byte offsets (must match the data block order in smartpay.asm) */
const O = {
    magic: 0, rev: 4, prodCount: 8, txCount: 12,
    prodId: 16, prodPrice: 96, prodStock: 176,
    txItemCnt: 256, txItemId: 336, txItemPrice: 736, txItemQty: 1136, txItemLine: 1536,
    txSub: 1936, txDisc: 2016, txTax: 2096, txFinal: 2176, txPaid: 2256, txRefunded: 2336, txTime: 2416,
    prodName: 2496, txStatus: 2816
};

/* ---------- binary <-> JSON ---------- */
function decode(buf) {
    if (buf.length !== DBSIZE || buf.readUInt32LE(O.magic) !== MAGIC) return null;
    const u = (off, i) => buf.readUInt32LE(off + i * 4);
    const prodCount = Math.min(u(O.prodCount, 0), MAXPROD);
    const txCount = Math.min(u(O.txCount, 0), MAXTX);

    const products = [];
    for (let i = 0; i < prodCount; i++) {
        const start = O.prodName + i * 16;
        let end = start;
        while (end < start + 16 && buf[end] !== 0) end++;
        products.push({
            id: u(O.prodId, i),
            name: buf.toString('latin1', start, end),
            price: u(O.prodPrice, i),
            stock: u(O.prodStock, i)
        });
    }
    const nameOf = id => (products.find(p => p.id === id) || { name: '' }).name;

    const transactions = [];
    for (let t = 0; t < txCount; t++) {
        const n = Math.min(u(O.txItemCnt, t), MAXITEMS);
        const items = [];
        for (let k = 0; k < n; k++) {
            const idx = t * MAXITEMS + k;
            const pid = u(O.txItemId, idx);
            items.push({ pid: pid, name: nameOf(pid), price: u(O.txItemPrice, idx), qty: u(O.txItemQty, idx), line: u(O.txItemLine, idx) });
        }
        const secs = u(O.txTime, t);
        transactions.push({
            id: t + 1,
            date: secs > 0 ? new Date(secs * 1000).toISOString() : null,
            items: items,
            subtotal: u(O.txSub, t),
            discount: u(O.txDisc, t),
            tax: u(O.txTax, t),
            final: u(O.txFinal, t),
            paid: u(O.txPaid, t),
            refunded: u(O.txRefunded, t),
            flags: buf[O.txStatus + t]
        });
    }
    return { rev: u(O.rev, 0), products: products, transactions: transactions };
}

function uint(v, what) {
    if (!Number.isInteger(v) || v < 0 || v > 0xFFFFFFFF) throw new Error('Invalid number for ' + what);
    return v;
}

function encode(state, rev) {
    const products = state.products, txs = state.transactions;
    if (!Array.isArray(products) || !Array.isArray(txs)) throw new Error('products and transactions must be lists');
    if (products.length > MAXPROD) throw new Error('Too many products (max ' + MAXPROD + ')');
    if (txs.length > MAXTX) throw new Error('Too many transactions (max ' + MAXTX + ')');

    const buf = Buffer.alloc(DBSIZE);
    const w = (off, i, v, what) => buf.writeUInt32LE(uint(v, what), off + i * 4);

    buf.writeUInt32LE(MAGIC, O.magic);
    buf.writeUInt32LE(rev >>> 0, O.rev);
    buf.writeUInt32LE(products.length, O.prodCount);
    buf.writeUInt32LE(txs.length, O.txCount);

    products.forEach((p, i) => {
        w(O.prodId, i, p.id, 'product id');
        w(O.prodPrice, i, p.price, 'price');
        w(O.prodStock, i, p.stock, 'stock');
        const name = String(p.name || '').replace(/[^\x20-\x7E]/g, '?').slice(0, 15);
        buf.write(name, O.prodName + i * 16, 'latin1');
    });

    txs.forEach((t, i) => {
        if (!Array.isArray(t.items) || t.items.length > MAXITEMS) throw new Error('Bad items in transaction ' + (i + 1));
        w(O.txItemCnt, i, t.items.length, 'item count');
        t.items.forEach((it, k) => {
            const idx = i * MAXITEMS + k;
            w(O.txItemId, idx, it.pid, 'item id');
            w(O.txItemPrice, idx, it.price, 'item price');
            w(O.txItemQty, idx, it.qty, 'item quantity');
            w(O.txItemLine, idx, it.line, 'item total');
        });
        w(O.txSub, i, t.subtotal, 'subtotal');
        w(O.txDisc, i, t.discount, 'discount');
        w(O.txTax, i, t.tax, 'tax');
        w(O.txFinal, i, t.final, 'final bill');
        w(O.txPaid, i, t.paid, 'paid');
        w(O.txRefunded, i, t.refunded, 'refunded');
        const secs = t.date ? Math.floor(Date.parse(t.date) / 1000) : 0;
        w(O.txTime, i, Number.isFinite(secs) && secs > 0 ? secs : 0, 'time');
        const flags = uint(t.flags, 'flags');
        if (flags > 255) throw new Error('Invalid flags');
        buf[O.txStatus + i] = flags;
    });
    return buf;
}

/* ---------- file access ---------- */
function readState() {
    if (!fs.existsSync(DATA_FILE)) return { rev: 0, products: [], transactions: [] };
    const state = decode(fs.readFileSync(DATA_FILE));
    if (!state) throw new Error('The data file is not in the expected format. Delete it (or use another path) and restart.');
    return state;
}

/* ---------- http ---------- */
const STATIC = {
    '/': ['index.html', 'text/html; charset=utf-8'],
    '/index.html': ['index.html', 'text/html; charset=utf-8'],
    '/style.css': ['style.css', 'text/css; charset=utf-8'],
    '/app.js': ['app.js', 'text/javascript; charset=utf-8']
};

function send(res, code, body, type) {
    res.writeHead(code, { 'Content-Type': type || 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
    res.end(typeof body === 'string' || Buffer.isBuffer(body) ? body : JSON.stringify(body));
}

const server = http.createServer((req, res) => {
    const url = req.url.split('?')[0];

    if (url === '/api/state' && req.method === 'GET') {
        try { return send(res, 200, readState()); }
        catch (e) { return send(res, 503, { error: e.message }); }
    }

    if (url === '/api/state' && req.method === 'PUT') {
        let body = '';
        req.on('data', c => { body += c; if (body.length > 1e6) req.destroy(); });
        req.on('end', () => {
            try {
                const incoming = JSON.parse(body);
                const current = readState();
                if (incoming.rev !== current.rev) {
                    return send(res, 409, current);          // somebody else (the console program) saved first
                }
                const next = current.rev + 1;
                fs.writeFileSync(DATA_FILE, encode(incoming, next));
                return send(res, 200, { rev: next });
            } catch (e) {
                const busy = e.code === 'EBUSY' || e.code === 'EPERM';
                return send(res, busy ? 503 : 400, { error: busy ? 'Data file is busy, try again.' : e.message });
            }
        });
        return;
    }

    if (req.method === 'GET' && STATIC[url]) {
        const file = path.join(__dirname, STATIC[url][0]);
        if (!fs.existsSync(file)) return send(res, 404, 'File not found: ' + STATIC[url][0], 'text/plain');
        return send(res, 200, fs.readFileSync(file), STATIC[url][1]);
    }

    send(res, 404, 'Not found', 'text/plain');
});

if (require.main === module) {
    server.listen(PORT, () => {
        console.log('Smart Pay server is running');
        console.log('  Website   : http://localhost:' + PORT);
        console.log('  Data file : ' + DATA_FILE);
        console.log('  (put this same path in smartpay.asm -> fileName)');
    });
}

module.exports = { encode, decode, DBSIZE, server };
