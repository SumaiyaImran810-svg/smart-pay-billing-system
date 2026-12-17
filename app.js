/* ====================================================================
   SMART PAY BILLING SYSTEM - frontend logic
   COAL (CEN325) Semester Project

   The first half of this file (ENGINE) is a one-to-one port of the
   MASM program in smartpay.asm. It uses the SAME rules:
     - whole rupees, every value kept in 1..32767 (signed 16-bit range)
     - discount = subtotal * 10 / 100 (integer division)
     - tax      = (subtotal - discount) * 10 / 100
     - status flag byte: bit0 PAID, bit1 PENDING, bit2 FAILED, bit3 REFUNDED
       (changed only with OR / AND-NOT / XOR, exactly like the assembly)
   The second half (UI) connects the HTML pages to that engine.

   DATA: when the page is opened through server.js (http://localhost:3000)
   all products / transactions are stored in smartpay.dat - the SAME file the
   MASM program uses - and the page refreshes itself every 2 seconds. If the
   page is opened by double-click (no server) it works alone and keeps its
   data in the browser.
   ==================================================================== */
(function () {
    'use strict';

    /* ================================================================
       ENGINE  (mirrors smartpay.asm)
       ================================================================ */
    const MAXTX = 20;          // MAXTX
    const MAXITEMS = 5;        // MAXITEMS
    const MAXPROD = 20;        // MAXPROD
    const MAXAMT = 32767;      // MAXAMT (signed 16-bit limit)

    const ST_PAID = 0b0001;
    const ST_PENDING = 0b0010;
    const ST_FAILED = 0b0100;
    const ST_REFUNDED = 0b1000;

    const STORAGE_KEY = 'smartpay_transactions_v3';
    const PRODUCT_KEY = 'smartpay_products_v1';

    const fmt = n => Number(n).toLocaleString('en-US');
    const rs = n => '₨ ' + fmt(n);            // web style
    const rsConsole = n => (n < 0 ? '-' : '') + 'Rs. ' + fmt(Math.abs(n)); // console style

    /* ReadPositive: invalid / negative / zero / too large -> error */
    function parseWhole(raw, label) {
        const s = String(raw === undefined || raw === null ? '' : raw).trim();
        if (!/^-?\d+$/.test(s)) return { ok: false, error: label + ': enter a whole number.' };
        const v = Number(s);
        if (v < 0) return { ok: false, error: label + ': negative values are not allowed.' };
        if (v === 0) return { ok: false, error: label + ': must be greater than zero.' };
        if (v > MAXAMT) return { ok: false, error: label + ': exceeds the 16-bit limit (' + fmt(MAXAMT) + ').' };
        return { ok: true, value: v };
    }

    const cartSubtotal = cart => cart.reduce((sum, it) => sum + it.line, 0);

    /* ---- product catalog ---- */
    const findProduct = (products, id) => products.find(p => p.id === id);
    const reservedInCart = (cart, id) => cart.filter(it => it.pid === id).reduce((s, it) => s + it.qty, 0);
    const availableStock = (products, cart, p) => p.stock - reservedInCart(cart, p.id);

    /* ManageProducts: add a new product, or add stock to an existing ID */
    function addProduct(products, f) {
        const id = parseWhole(f.id, 'Product ID');
        if (!id.ok) return id;
        const existing = findProduct(products, id.value);
        if (existing) {
            const add = parseWhole(f.stock, 'Stock quantity');
            if (!add.ok) return add;
            if (existing.stock + add.value > MAXAMT) return { ok: false, error: 'Stock would exceed ' + fmt(MAXAMT) + '.' };
            existing.stock += add.value;
            return { ok: true, restock: true, product: existing };
        }
        if (products.length >= MAXPROD) return { ok: false, error: 'Product catalog is full (' + MAXPROD + ' products).' };
        const price = parseWhole(f.price, 'Unit price');
        if (!price.ok) return price;
        const stock = parseWhole(f.stock, 'Stock quantity');
        if (!stock.ok) return stock;
        const p = { id: id.value, name: String(f.name || '').trim(), price: price.value, stock: stock.value };
        products.push(p);
        return { ok: true, restock: false, product: p };
    }

    /* GenerateBill: add one item. Price comes from the catalog; stock is checked. */
    function addItem(cart, products, f) {
        if (cart.length >= MAXITEMS) return { ok: false, error: 'Maximum of ' + MAXITEMS + ' items reached.' };
        if (!String(f.pid || '').trim()) return { ok: false, error: 'Select a product first.' };
        const id = parseWhole(f.pid, 'Product ID');
        if (!id.ok) return id;
        const p = findProduct(products, id.value);
        if (!p) return { ok: false, error: 'Product ID not found in catalog.' };
        const qty = parseWhole(f.qty, 'Quantity');
        if (!qty.ok) return qty;

        const avail = availableStock(products, cart, p);
        if (avail <= 0) return { ok: false, error: 'Sorry, this product is OUT OF STOCK.' };
        if (qty.value > avail) return { ok: false, error: 'Only ' + avail + ' available in stock. Enter a smaller quantity.' };

        const line = p.price * qty.value;
        if (line > MAXAMT || cartSubtotal(cart) + line > MAXAMT) {
            return { ok: false, error: 'Overflow: the bill would exceed ' + fmt(MAXAMT) + '. Re-enter the quantity.' };
        }
        const item = { pid: p.id, name: p.name, price: p.price, qty: qty.value, line: line };
        cart.push(item);
        return { ok: true, item: item };
    }

    /* TaxDiscount: discount 10%, then tax 10% on the discounted amount */
    function calcBill(subtotal) {
        const discount = Math.floor(subtotal * 10 / 100);
        const taxable = subtotal - discount;
        const tax = Math.floor(taxable * 10 / 100);
        return { subtotal: subtotal, discount: discount, taxable: taxable, tax: tax, final: taxable + tax };
    }

    /* TaxDiscount (commit part): save the bill as a PENDING transaction */
    function createTransaction(list, cart, products) {
        if (list.length >= MAXTX) return { ok: false, error: 'Transaction history is full (' + MAXTX + ' records).' };
        for (const it of cart) {                           // stock may have changed (console / other tab)
            const p = findProduct(products, it.pid);
            const need = cart.filter(x => x.pid === it.pid).reduce((s, x) => s + x.qty, 0);
            if (!p || need > p.stock) {
                return { ok: false, error: 'Stock changed: only ' + (p ? p.stock : 0) + ' left for product ' + it.pid + '. Clear the items and make the bill again.' };
            }
        }
        const c = calcBill(cartSubtotal(cart));
        const tx = {
            id: list.length + 1,
            date: new Date().toISOString(),
            items: cart.map(it => Object.assign({}, it)),
            subtotal: c.subtotal,
            discount: c.discount,
            tax: c.tax,
            final: c.final,
            paid: 0,
            refunded: 0,
            flags: ST_PENDING
        };
        cart.forEach(it => {                               // reduce catalog stock
            const p = findProduct(products, it.pid);
            if (p) p.stock -= it.qty;
        });
        list.push(tx);
        return { ok: true, tx: tx };
    }

    /* ProcessPayment: partial payments allowed; invalid amount sets FAILED */
    function pay(tx, raw) {
        const p = parseWhole(raw, 'Amount paid');
        if (!p.ok) {
            tx.flags |= ST_FAILED;                       // OR  -> set FAILED
            return { ok: false, error: p.error };
        }
        tx.paid += p.value;
        tx.flags &= ~ST_FAILED;                          // AND NOT -> clear FAILED
        if (tx.paid >= tx.final) {
            tx.flags |= ST_PAID;                         // OR  -> set PAID
            tx.flags &= ~ST_PENDING;                     // AND NOT -> clear PENDING
            return { ok: true, full: true, change: tx.paid - tx.final };
        }
        return { ok: true, full: false, remaining: tx.final - tx.paid };
    }

    /* Refund: signed amount (NEG), toggles PAID off with XOR on full refund */
    function refund(tx, raw, products) {
        if (tx.paid < tx.final) return { ok: false, error: 'Refund not allowed: bill is not paid in full.' };
        const refundable = tx.final - tx.refunded;
        if (refundable === 0) return { ok: false, error: 'Nothing left to refund on this transaction.' };
        const r = parseWhole(raw, 'Refund amount');
        if (!r.ok) return r;
        if (r.value > refundable) return { ok: false, error: 'Refund is more than the refundable amount.' };

        const refundAmt = -r.value;                      // NEG
        tx.refunded += r.value;
        tx.flags |= ST_REFUNDED;                         // OR  -> set REFUNDED
        if (tx.refunded === tx.final && (tx.flags & ST_PAID)) {
            tx.flags ^= ST_PAID;                         // XOR -> toggle PAID off
        }
        if (tx.refunded === tx.final) {                  // full refund -> items go back to stock
            tx.items.forEach(it => {
                const p = findProduct(products, it.pid);
                if (p) p.stock += it.qty;
            });
        }
        return { ok: true, refundAmt: refundAmt, net: tx.final - tx.refunded };
    }

    /* GetStatusCode: 0 pending, 1 completed, 2 failed, 3 refunded, 4 part-refunded */
    function statusCode(tx) {
        if (tx.flags & ST_REFUNDED) return tx.refunded >= tx.final ? 3 : 4;
        if (tx.flags & ST_PAID) return 1;
        if (tx.flags & ST_FAILED) return 2;
        return 0;
    }
    const STATUS = [
        { label: 'PENDING', text: 'Pending', cls: 'status-pending', banner: '*** Payment Pending ***' },
        { label: 'COMPLETED', text: 'Completed', cls: 'status-completed', banner: '*** Payment Successful ***' },
        { label: 'FAILED', text: 'Failed', cls: 'status-failed', banner: '*** Payment Failed ***' },
        { label: 'REFUNDED', text: 'Refunded', cls: 'status-refunded', banner: '*** Refund Processed ***' },
        { label: 'PART-REFUNDED', text: 'Part-Refunded', cls: 'status-partial', banner: '*** Refund Processed ***' }
    ];

    const flagsBinary = tx => tx.flags.toString(2).padStart(8, '0');

    /* PrintReceipt: exactly the text the console program prints */
    const lead = label => (label + ' ').padEnd(25, '.') + ' ';
    function consoleReceipt(tx) {
        const L = [];
        L.push('----------------------------------------');
        L.push('Transaction No. ' + tx.id);
        tx.items.forEach(it => {
            L.push('  Product ID ' + it.pid + ': ' + rsConsole(it.price) + ' x ' + it.qty + ' = ' + rsConsole(it.line));
        });
        L.push('----------------------------------------');
        L.push(lead('Product subtotal') + rsConsole(tx.subtotal));
        L.push(lead('Discount') + rsConsole(-tx.discount));
        L.push(lead('Tax (10%)') + rsConsole(tx.tax));
        L.push(lead('Final bill') + rsConsole(tx.final));
        L.push(lead('Amount paid') + rsConsole(tx.paid));
        if (tx.paid >= tx.final) L.push(lead('Change returned') + rsConsole(tx.paid - tx.final));
        else L.push(lead('Remaining balance') + rsConsole(tx.final - tx.paid));
        if (tx.refunded > 0) {
            L.push(lead('Total refunded') + rsConsole(-tx.refunded));
            L.push(lead('Adjusted balance') + rsConsole(tx.final - tx.refunded));
        }
        const st = STATUS[statusCode(tx)];
        L.push(lead('Payment status') + st.label);
        L.push('');
        L.push('          ' + st.banner);
        return L.join('\n');
    }

    /* ================================================================
       UI
       ================================================================ */
    const $ = id => document.getElementById(id);
    const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const txCode = id => 'TXN-' + String(id).padStart(3, '0');

    let transactions = [];
    let products = [];
    let cart = [];
    let calc = null;

    let mode = 'local';        // 'server' = shared smartpay.dat, 'local' = this browser only
    let rev = 0;               // revision of smartpay.dat we last saw
    let flushing = false;
    let dirty = false;

    function loadData(key) {
        try {
            const raw = localStorage.getItem(key);
            const data = raw ? JSON.parse(raw) : [];
            return Array.isArray(data) ? data : [];
        } catch (e) {
            return [];
        }
    }
    function saveLocal() {
        try {
            localStorage.setItem(STORAGE_KEY, JSON.stringify(transactions));
            localStorage.setItem(PRODUCT_KEY, JSON.stringify(products));
        } catch (e) { /* ignore */ }
    }

    /* ---------- shared data file (through server.js) ---------- */
    async function api(method, body) {
        const res = await fetch('/api/state', {
            method: method,
            headers: { 'Content-Type': 'application/json' },
            body: body ? JSON.stringify(body) : undefined
        });
        let data = {};
        try { data = await res.json(); } catch (e) { /* no body */ }
        return { status: res.status, data: data };
    }

    function applyState(s) {
        transactions = s.transactions || [];
        products = s.products || [];
        rev = s.rev;
    }

    async function putState() {
        try {
            const r = await api('PUT', { rev: rev, products: products, transactions: transactions });
            if (r.status === 409) {
                applyState(r.data);
                renderAll();
                toast('The console program changed the data first. Latest data loaded - please repeat your last action.');
            } else if (r.status === 200) {
                rev = r.data.rev;
            } else {
                toast('Save failed: ' + (r.data.error || r.status));
            }
        } catch (e) {
            toast('Could not reach the server.');
        }
    }

    async function persist() {
        if (mode !== 'server') { saveLocal(); return; }
        dirty = true;
        if (flushing) return;
        flushing = true;
        while (dirty) {
            dirty = false;
            await putState();
        }
        flushing = false;
    }

    async function poll() {
        if (mode !== 'server' || flushing) return;
        try {
            const r = await api('GET');
            if (r.status === 200 && !flushing && r.data.rev !== rev) {
                applyState(r.data);
                renderAll();
                toast('Updated from the console program');
            }
            setSync(r.status === 200);
        } catch (e) {
            setSync(false);
        }
    }

    function setSync(connected) {
        const el = $('sync-status');
        if (mode === 'server') {
            el.textContent = connected ? '● Live: shared with console (smartpay.dat)' : '○ Server not reachable';
            el.className = 'sync-status ' + (connected ? 'sync-on' : 'sync-off');
        } else {
            el.textContent = '○ Offline mode: data stays in this browser';
            el.className = 'sync-status sync-off';
        }
    }

    const dateText = t => t.date ? new Date(t.date).toLocaleDateString() : '-';
    const dateTimeText = t => t.date ? new Date(t.date).toLocaleString() : 'created in console';

    let toastTimer;
    function toast(msg) {
        const t = $('toast');
        t.textContent = msg;
        t.classList.add('show');
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => t.classList.remove('show'), 2800);
    }

    function showMessage(id, text, kind) {
        const m = $(id);
        m.textContent = text;
        m.className = 'message ' + kind;
    }
    function hideMessage(id) {
        $(id).className = 'message hidden';
    }

    function statusBadge(tx) {
        const st = STATUS[statusCode(tx)];
        return '<span class="status ' + st.cls + '">' + st.text + '</span>';
    }

    /* ---------- dashboard ---------- */
    function renderDashboard() {
        $('total-transactions').textContent = transactions.length;
        $('total-sales').textContent = rs(transactions.reduce((s, t) => s + (t.paid >= t.final ? t.final : 0), 0));
        $('pending-payments').textContent = transactions.filter(t => t.paid < t.final).length;
        $('total-refunds').textContent = rs(transactions.reduce((s, t) => s + t.refunded, 0));

        const body = $('recent-table');
        if (!transactions.length) {
            body.innerHTML = '<tr><td colspan="5" class="empty-cell">No transactions yet.</td></tr>';
            return;
        }
        body.innerHTML = transactions.slice(-5).reverse().map(t =>
            '<tr><td>' + txCode(t.id) + '</td>' +
            '<td>' + dateText(t) + '</td>' +
            '<td>' + rs(t.final) + '</td>' +
            '<td>' + rs(t.paid) + '</td>' +
            '<td>' + statusBadge(t) + '</td></tr>'
        ).join('');
    }

    /* ---------- history ---------- */
    function renderHistory() {
        const body = $('history-table');
        if (!transactions.length) {
            body.innerHTML = '<tr><td colspan="8" class="empty-cell">No transactions yet.</td></tr>';
            return;
        }
        body.innerHTML = transactions.map(t => {
            const names = t.items.map(i => i.name || ('ID ' + i.pid)).join(', ');
            const actions = [];
            if (t.paid < t.final) actions.push('<button class="mini-btn" data-act="pay" data-id="' + t.id + '">Pay</button>');
            if (t.paid >= t.final && t.refunded < t.final) actions.push('<button class="mini-btn" data-act="refund" data-id="' + t.id + '">Refund</button>');
            actions.push('<button class="mini-btn" data-act="receipt" data-id="' + t.id + '">Receipt</button>');
            return '<tr><td>' + txCode(t.id) + '</td>' +
                '<td title="' + esc(names) + '">' + esc(names.length > 28 ? names.slice(0, 27) + '…' : names) + '</td>' +
                '<td>' + rs(t.subtotal) + '</td>' +
                '<td>' + rs(t.final) + '</td>' +
                '<td>' + rs(t.paid) + '</td>' +
                '<td>' + statusBadge(t) + '</td>' +
                '<td class="flags">' + flagsBinary(t) + '</td>' +
                '<td>' + actions.join('') + '</td></tr>';
        }).join('');
    }

    /* ---------- selects ---------- */
    function fillSelect(sel, list, placeholder, labelFn) {
        const keep = sel.value;
        sel.innerHTML = '<option value="">' + placeholder + '</option>' +
            list.map(t => '<option value="' + t.id + '">' + esc(labelFn(t)) + '</option>').join('');
        if (keep && list.some(t => String(t.id) === keep)) sel.value = keep;
    }
    function refreshSelects() {
        fillSelect($('payment-bill'), transactions.filter(t => t.paid < t.final), 'Select a bill',
            t => txCode(t.id) + ' - due ' + rs(t.final - t.paid));
        fillSelect($('refund-transaction'), transactions.filter(t => t.paid >= t.final && t.refunded < t.final),
            'Select a completed transaction',
            t => txCode(t.id) + ' - refundable ' + rs(t.final - t.refunded));
        fillSelect($('receipt-select'), transactions, 'Select a transaction',
            t => txCode(t.id) + ' - ' + rs(t.final) + ' (' + STATUS[statusCode(t)].text + ')');
        updatePaymentDue();
        updateRefundable();
        renderReceipt();
    }

    const findTx = id => transactions.find(t => String(t.id) === String(id));

    function updatePaymentDue() {
        const t = findTx($('payment-bill').value);
        $('amount-due').textContent = t ? rs(t.final - t.paid) : rs(0);
    }
    function updateRefundable() {
        const t = findTx($('refund-transaction').value);
        $('refundable-amount').textContent = t ? rs(t.final - t.refunded) : rs(0);
    }

    function refreshAll() {
        renderAll();
        persist();
    }

    function renderAll() {
        renderDashboard();
        renderHistory();
        renderProducts();
        refreshSelects();
        refreshProductSelect();
    }

    /* ---------- receipt ---------- */
    function renderReceipt() {
        const t = findTx($('receipt-select').value);
        const box = $('receipt-content');
        if (!t) {
            box.classList.add('hidden');
            $('print-receipt').classList.add('hidden');
            $('console-wrap').classList.add('hidden');
            return;
        }
        const st = STATUS[statusCode(t)];
        const items = t.items.map(i =>
            '<div class="receipt-line"><span>' + esc(i.name || ('Product ' + i.pid)) + ' (ID ' + i.pid + ') · ' +
            rs(i.price) + ' × ' + i.qty + '</span><span>' + rs(i.line) + '</span></div>').join('');
        const balance = t.paid >= t.final
            ? '<div class="receipt-line"><span>Change Returned</span><span>' + rs(t.paid - t.final) + '</span></div>'
            : '<div class="receipt-line"><span>Remaining Balance</span><span>' + rs(t.final - t.paid) + '</span></div>';
        const refunds = t.refunded > 0
            ? '<div class="receipt-line"><span>Total Refunded</span><span>− ' + rs(t.refunded) + '</span></div>' +
              '<div class="receipt-line"><span>Adjusted Balance</span><span>' + rs(t.final - t.refunded) + '</span></div>'
            : '';
        box.innerHTML =
            '<div class="receipt-header"><h2>SMART PAY</h2><p>' + txCode(t.id) + ' · ' + dateTimeText(t) + '</p></div>' +
            items +
            '<div class="receipt-line"><span>Subtotal</span><span>' + rs(t.subtotal) + '</span></div>' +
            '<div class="receipt-line"><span>Discount (10%)</span><span>− ' + rs(t.discount) + '</span></div>' +
            '<div class="receipt-line"><span>Tax (10%)</span><span>' + rs(t.tax) + '</span></div>' +
            '<div class="receipt-line receipt-total"><span>Final Bill</span><span>' + rs(t.final) + '</span></div>' +
            '<div class="receipt-line"><span>Amount Paid</span><span>' + rs(t.paid) + '</span></div>' +
            balance + refunds +
            '<div class="receipt-line"><span>Status</span><span class="status ' + st.cls + '">' + st.text + '</span></div>' +
            '<div class="receipt-footer">Thank you for using Smart Pay</div>';
        box.classList.remove('hidden');
        $('print-receipt').classList.remove('hidden');
        $('console-view').textContent = consoleReceipt(t);
        $('console-wrap').classList.remove('hidden');
    }

    /* ---------- products ---------- */
    function stockBadge(stock) {
        if (stock <= 0) return '<span class="status status-failed">Out of Stock</span>';
        if (stock <= 5) return '<span class="status status-pending">Low Stock</span>';
        return '<span class="status status-completed">In Stock</span>';
    }

    function renderProducts() {
        const body = $('product-table');
        if (!products.length) {
            body.innerHTML = '<tr><td colspan="5" class="empty-cell">No products yet. Add one above.</td></tr>';
            return;
        }
        body.innerHTML = products.map(p =>
            '<tr><td>' + p.id + '</td><td>' + esc(p.name || '-') + '</td><td>' + rs(p.price) + '</td>' +
            '<td>' + p.stock + '</td><td>' + stockBadge(p.stock) + '</td></tr>').join('');
    }

    function refreshProductSelect() {
        const sel = $('product-id');
        const keep = sel.value;
        sel.innerHTML = '<option value="">Select a product</option>' + products.map(p => {
            const avail = availableStock(products, cart, p);
            const label = p.id + ' - ' + (p.name || 'Product') + ' (' + rs(p.price) + ', ' +
                (avail > 0 ? avail + ' left' : 'out of stock') + ')';
            return '<option value="' + p.id + '"' + (avail <= 0 ? ' disabled' : '') + '>' + esc(label) + '</option>';
        }).join('');
        if (keep && products.some(p => String(p.id) === keep && availableStock(products, cart, p) > 0)) sel.value = keep;
        onProductPick();
    }

    function onProductPick() {
        const p = findProduct(products, Number($('product-id').value));
        $('product-name').value = p ? (p.name || 'Product ' + p.id) : '';
        $('product-price').value = p ? rs(p.price) : '';
        $('stock-hint').textContent = p ? 'Available stock: ' + availableStock(products, cart, p) : '';
    }
    $('product-id').addEventListener('change', onProductPick);

    $('product-form').addEventListener('submit', e => {
        e.preventDefault();
        const r = addProduct(products, {
            id: $('prod-id').value,
            name: $('prod-name').value,
            price: $('prod-price').value,
            stock: $('prod-stock').value
        });
        if (!r.ok) {
            showMessage('prod-message', r.error, 'error');
            return;
        }
        $('product-form').reset();
        refreshAll();
        showMessage('prod-message', (r.restock ? 'Stock added (price unchanged). ' : 'Product saved. ') +
            'Stock now: ' + r.product.stock, 'success');
    });
    $('product-form').addEventListener('reset', () => hideMessage('prod-message'));

    /* ---------- bill: cart ---------- */
    function renderCart() {
        refreshProductSelect();
        const panel = $('cart-panel');
        if (!cart.length) {
            panel.classList.add('hidden');
            return;
        }
        panel.classList.remove('hidden');
        $('cart-count').textContent = cart.length + ' of ' + MAXITEMS + ' items · subtotal ' + rs(cartSubtotal(cart));
        $('cart-table').innerHTML = cart.map((it, i) =>
            '<tr><td>' + it.pid + '</td><td>' + esc(it.name || '-') + '</td><td>' + rs(it.price) + '</td>' +
            '<td>' + it.qty + '</td><td>' + rs(it.line) + '</td>' +
            '<td><button class="mini-btn danger" data-remove="' + i + '">Remove</button></td></tr>').join('');
    }

    function resetDraft() {
        cart = [];
        calc = null;
        $('bill-result').classList.add('hidden');
        renderCart();
    }

    $('bill-form').addEventListener('submit', e => {
        e.preventDefault();
        const r = addItem(cart, products, {
            pid: $('product-id').value,
            qty: $('product-quantity').value
        });
        if (!r.ok) {
            showMessage('bill-message', r.error, 'error');
            return;
        }
        hideMessage('bill-message');
        $('bill-form').reset();
        $('bill-result').classList.add('hidden');   // bill must be generated again after a change
        calc = null;
        renderCart();
        toast('Item total: ' + rs(r.item.line));
    });
    $('bill-form').addEventListener('reset', () => {
        hideMessage('bill-message');
        setTimeout(onProductPick, 0);
    });

    $('cart-table').addEventListener('click', e => {
        const b = e.target.closest('[data-remove]');
        if (!b) return;
        cart.splice(Number(b.dataset.remove), 1);
        $('bill-result').classList.add('hidden');
        calc = null;
        renderCart();
    });

    $('clear-cart').addEventListener('click', resetDraft);

    $('generate-bill').addEventListener('click', () => {
        if (!cart.length) {
            showMessage('bill-message', 'Add at least one item first.', 'error');
            return;
        }
        calc = calcBill(cartSubtotal(cart));
        $('draft-id').textContent = 'Draft bill · ' + cart.length + (cart.length === 1 ? ' item' : ' items');
        $('result-items').innerHTML = cart.map(it =>
            '<div class="bill-item"><div><strong>' + esc(it.name || ('Product ' + it.pid)) + '</strong>' +
            '<p>ID ' + it.pid + ' · ' + rs(it.price) + ' × ' + it.qty + '</p></div><strong>' + rs(it.line) + '</strong></div>').join('');
        $('calc-subtotal').textContent = rs(calc.subtotal);
        $('calc-discount').textContent = '− ' + rs(calc.discount);
        $('calc-tax').textContent = rs(calc.tax);
        $('calc-final').textContent = rs(calc.final);
        $('bill-result').classList.remove('hidden');
    });

    $('cancel-draft').addEventListener('click', () => {
        resetDraft();
        toast('Bill cancelled');
    });

    $('go-payment').addEventListener('click', () => {
        if (!cart.length) return;
        const r = createTransaction(transactions, cart, products);
        if (!r.ok) {
            showMessage('bill-message', r.error, 'error');
            return;
        }
        resetDraft();
        refreshAll();
        toast(txCode(r.tx.id) + ' saved (Pending)');
        goTo('payment', 'payment-bill', r.tx.id);
    });

    /* ---------- payment ---------- */
    $('payment-bill').addEventListener('change', () => {
        updatePaymentDue();
        hideMessage('payment-message');
    });

    $('payment-form').addEventListener('submit', e => {
        e.preventDefault();
        const t = findTx($('payment-bill').value);
        if (!t) {
            showMessage('payment-message', 'Select an unpaid bill first.', 'error');
            return;
        }
        const r = pay(t, $('amount-paid').value);
        refreshAll();
        if (!r.ok) {
            showMessage('payment-message', r.error + ' (payment attempt marked FAILED)', 'error');
            return;
        }
        $('amount-paid').value = '';
        if (r.full) {
            showMessage('payment-message', 'Payment Successful. Change returned: ' + rs(r.change), 'success');
            toast('Payment successful');
        } else {
            showMessage('payment-message', 'Insufficient payment. Remaining balance: ' + rs(r.remaining), 'info');
            $('payment-bill').value = String(t.id);
            updatePaymentDue();
        }
    });

    /* ---------- refund ---------- */
    $('refund-transaction').addEventListener('change', () => {
        updateRefundable();
        hideMessage('refund-message');
    });

    $('refund-form').addEventListener('submit', e => {
        e.preventDefault();
        const t = findTx($('refund-transaction').value);
        if (!t) {
            showMessage('refund-message', 'Select a completed transaction first.', 'error');
            return;
        }
        const r = refund(t, $('refund-amount').value, products);
        if (!r.ok) {
            showMessage('refund-message', r.error, 'error');
            return;
        }
        $('refund-amount').value = '';
        refreshAll();
        showMessage('refund-message',
            'Refund processed: − ' + rs(-r.refundAmt) + '. Adjusted balance: ' + rs(r.net), 'success');
        toast('Refund processed');
    });

    /* ---------- receipt / history actions ---------- */
    $('receipt-select').addEventListener('change', renderReceipt);
    $('print-receipt').addEventListener('click', () => window.print());

    $('history-table').addEventListener('click', e => {
        const b = e.target.closest('[data-act]');
        if (!b) return;
        const id = b.dataset.id;
        if (b.dataset.act === 'pay') goTo('payment', 'payment-bill', id);
        if (b.dataset.act === 'refund') goTo('refund', 'refund-transaction', id);
        if (b.dataset.act === 'receipt') goTo('receipt', 'receipt-select', id);
    });

    $('clear-history').addEventListener('click', () => {
        if (!transactions.length) return;
        if (!window.confirm('Delete all transactions? This cannot be undone.')) return;
        transactions = [];
        refreshAll();
        toast('All data cleared');
    });

    /* ---------- navigation ---------- */
    const HEADINGS = {
        dashboard: ['Workspace / Overview', 'Dashboard Overview'],
        products: ['Workspace / Inventory', 'Manage Products'],
        'new-bill': ['Workspace / Billing', 'Generate New Bill'],
        payment: ['Workspace / Billing', 'Process Payment'],
        refund: ['Workspace / Billing', 'Process Refund'],
        receipt: ['Workspace / Billing', 'Print Receipt'],
        history: ['Workspace / Records', 'Transaction History']
    };

    function setActive(section) {
        document.querySelectorAll('.nav-link').forEach(a =>
            a.classList.toggle('active', a.getAttribute('href') === '#' + section));
        const h = HEADINGS[section];
        if (h) {
            document.querySelector('.breadcrumb').textContent = h[0];
            $('page-heading').textContent = h[1];
        }
    }

    function goTo(section, selectId, value) {
        if (selectId) {
            const sel = $(selectId);
            sel.value = String(value);
            sel.dispatchEvent(new Event('change'));
        }
        const el = $(section);
        if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
        setActive(section);
    }

    document.querySelectorAll('.nav-link, .text-link').forEach(a => {
        a.addEventListener('click', () => {
            const id = a.getAttribute('href').slice(1);
            setTimeout(() => setActive(id), 0);
        });
    });

    window.addEventListener('scroll', () => {
        let current = 'dashboard';
        Object.keys(HEADINGS).forEach(id => {
            const el = $(id);
            if (el && el.getBoundingClientRect().top <= 140) current = id;
        });
        setActive(current);
    }, { passive: true });

    /* ---------- start ---------- */
    $('today-date').textContent = new Date().toLocaleDateString(undefined,
        { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' });

    (async function start() {
        try {
            const r = await api('GET');
            if (r.status === 200) {
                mode = 'server';
                applyState(r.data);
                setInterval(poll, 2000);
            } else if (r.status === 503) {
                toast(r.data.error || 'Data file problem');
            }
        } catch (e) { /* no server: stay in local mode */ }
        if (mode === 'local') {
            transactions = loadData(STORAGE_KEY);
            products = loadData(PRODUCT_KEY);
        }
        setSync(true);
        renderAll();
    })();
})();
