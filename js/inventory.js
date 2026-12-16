/**
 * Curis Health - Chemist Inventory & Medicines Module
 */

import { store } from './store.js';
import { esc, showToast } from './ui.js';

export function renderInventoryView(container, role) {
  const medicines = store.getMedicines();
  const suppliers = store.getSuppliers();

  const lowStockCount = medicines.filter(m => m.stock <= m.minReorderLevel).length;
  const liveError = store.getLiveError();
  const emptyText = store.isLiveLoading() ? 'Loading from the database...' : 'No medicines found.';

  container.innerHTML = `
    <div class="view-header-bar">
      <div>
        <h2 style="font-size: 1.75rem; font-weight: 800;">Chemist Inventory & Stock Catalog</h2>
        <p style="color: var(--text-secondary); font-size: 0.9rem;">Track drug stock levels, batch numbers, expiry dates, and supplier re-orders.</p>
      </div>
      ${role === 'admin' || role === 'chemist' ? `
        <button class="btn btn-primary" id="btn-add-medicine"><i class="fa-solid fa-plus-circle"></i> + Add New Medicine</button>
      ` : ''}
    </div>

    ${liveError ? `
      <div style="background: rgba(244,63,94,0.12); border: 1px solid rgba(244,63,94,0.3); padding: 0.85rem 1.25rem; border-radius: var(--radius-lg); margin-bottom: 1.25rem; color: var(--rose); font-size: 0.9rem;">
        <i class="fa-solid fa-circle-exclamation"></i> Could not load data from the database: ${esc(liveError)}
      </div>
    ` : ''}

    <!-- Alert Banner if Low Stock -->
    ${lowStockCount > 0 ? `
      <div style="background: rgba(244,63,94,0.12); border: 1px solid rgba(244,63,94,0.3); padding: 1rem 1.25rem; border-radius: var(--radius-lg); margin-bottom: 1.5rem; display: flex; align-items: center; justify-content: space-between;">
        <div style="display: flex; align-items: center; gap: 0.75rem; color: var(--rose);">
          <i class="fa-solid fa-triangle-exclamation" style="font-size: 1.5rem;"></i>
          <div>
            <strong style="font-size: 0.95rem;">${lowStockCount} Medicine(s) Below Minimum Re-order Level!</strong>
            <div style="font-size: 0.8rem; color: var(--text-secondary);">Restock requested to prevent inventory stockouts.</div>
          </div>
        </div>
        <button class="btn btn-sm btn-secondary" style="border-color: var(--rose); color: var(--rose);" onclick="document.getElementById('inventory-search-input').value='Low Stock'; document.getElementById('inventory-search-input').dispatchEvent(new Event('input'));">
          Filter Low Stock
        </button>
      </div>
    ` : ''}

    <div style="margin-bottom: 1.25rem; display: flex; gap: 1rem;">
      <div class="topbar-search" style="width: 100%; max-width: 400px;">
        <i class="fa-solid fa-magnifying-glass" style="color: var(--text-muted);"></i>
        <input type="text" id="inventory-search-input" placeholder="Search medicine by name, category, SKU or batch...">
      </div>
    </div>

    <div class="table-card">
      <table class="data-table">
        <thead>
          <tr>
            <th>SKU & Name</th>
            <th>Category</th>
            <th>Stock Count</th>
            <th>Unit Price</th>
            <th>Batch & Expiry</th>
            <th>Supplier</th>
            <th>Action</th>
          </tr>
        </thead>
        <tbody id="inventory-table-body">
          ${renderInventoryRows(medicines, role, emptyText)}
        </tbody>
      </table>
    </div>

    <!-- Suppliers Table Section -->
    <div style="margin-top: 3rem;">
      <h3 style="font-size: 1.25rem; font-weight: 700; margin-bottom: 1rem; color: var(--cyan);"><i class="fa-solid fa-truck-field"></i> Pharmaceutical Suppliers</h3>
      <div class="table-card">
        <table class="data-table">
          <thead>
            <tr>
              <th>Supplier Name</th>
              <th>Contact Person</th>
              <th>Phone</th>
              <th>Email</th>
              <th>Lead Time</th>
              <th>Rating</th>
            </tr>
          </thead>
          <tbody>
            ${suppliers.map(s => `
              <tr>
                <td style="font-weight: 700;">${esc(s.name)}</td>
                <td>${esc(s.contactPerson)}</td>
                <td>${esc(s.phone)}</td>
                <td style="color:var(--cyan);">${esc(s.email)}</td>
                <td>${s.leadTimeDays != null ? `${esc(s.leadTimeDays)} days` : '-'}</td>
                <td>${s.rating != null ? `<span class="status-badge active"><i class="fa-solid fa-star" style="color:var(--amber);"></i> ${esc(s.rating)}</span>` : '-'}</td>
              </tr>
            `).join('')}
            ${suppliers.length === 0 ? `<tr><td colspan="6" style="text-align: center; color: var(--text-muted); padding: 1.5rem;">No suppliers recorded yet.</td></tr>` : ''}
          </tbody>
        </table>
      </div>
    </div>
  `;

  // Real accounts: supplier choices come from the database
  const supplierSelect = document.getElementById('med-supplier');
  if (supplierSelect && store.isRealAuth()) {
    supplierSelect.innerHTML = '<option value="">- No supplier -</option>' +
      suppliers.map(s => `<option value="${esc(s.id)}">${esc(s.name)}</option>`).join('');
  }

  // Search listener
  const searchInput = document.getElementById('inventory-search-input');
  if (searchInput) {
    searchInput.addEventListener('input', (e) => {
      const q = e.target.value.toLowerCase();
      const filtered = store.getMedicines().filter(m => {
        if (q === 'low stock') return m.stock <= m.minReorderLevel;
        return m.name.toLowerCase().includes(q) || m.category.toLowerCase().includes(q) || m.sku.toLowerCase().includes(q);
      });
      document.getElementById('inventory-table-body').innerHTML = renderInventoryRows(filtered, role, 'No medicines found.');
    });
  }

  document.getElementById('btn-add-medicine')?.addEventListener('click', () => {
    const modal = document.getElementById('add-medicine-modal');
    if (modal) modal.classList.add('active');
  });
}

function renderInventoryRows(medicines, role, emptyText = 'No medicines found.') {
  if (medicines.length === 0) {
    return `<tr><td colspan="7" style="text-align: center; color: var(--text-muted); padding: 2rem;">${esc(emptyText)}</td></tr>`;
  }

  return medicines.map(m => {
    const isLow = m.stock <= m.minReorderLevel;
    return `
      <tr>
        <td>
          <div style="font-weight: 700; color: var(--text-primary);">${esc(m.name)}</div>
          <div style="font-size: 0.78rem; color: var(--text-muted);">${esc(m.sku)} • Batch: ${esc(m.batchNo)}</div>
        </td>
        <td><span class="status-badge active">${esc(m.category)}</span></td>
        <td>
          <span style="font-size: 1.05rem; font-weight: 700; color: ${isLow ? 'var(--rose)' : 'var(--emerald)'};">
            ${esc(m.stock)} units
          </span>
          ${isLow ? `<span class="status-badge low-stock" style="margin-left:0.4rem;">Low Stock</span>` : ''}
        </td>
        <td style="font-weight: 700; color: var(--emerald);">KSh ${m.unitPrice.toFixed(2)}</td>
        <td style="font-size: 0.825rem; color: var(--text-secondary);">${esc(m.expiryDate || '-')}</td>
        <td style="font-size: 0.85rem; color: var(--text-muted);">${esc(m.supplier)}</td>
        <td>
          ${role === 'admin' || role === 'chemist' ? `
            <button class="btn btn-sm btn-secondary" onclick="window.quickRestock('${esc(m.id)}')"><i class="fa-solid fa-boxes-packing"></i> ${store.isRealAuth() ? 'Restock' : 'Restock +50'}</button>
          ` : `<span style="font-size: 0.8rem; color: var(--text-muted);">Available</span>`}
        </td>
      </tr>
    `;
  }).join('');
}

window.quickRestock = async (medId) => {
  // Demo accounts: quick +50 as before
  if (!store.isRealAuth()) {
    await store.updateStock(medId, 50);
    showToast('Restocked 50 units successfully!', 'success');
    return;
  }

  // Real accounts: stock is added as a batch, which needs an expiry date
  const med = store.getMedicines().find(m => m.id === medId);
  if (!med) return;
  openRestockModal(med);
};

function ensureRestockModal() {
  let modal = document.getElementById('restock-modal');
  if (modal) return modal;

  modal = document.createElement('div');
  modal.className = 'modal-overlay';
  modal.id = 'restock-modal';
  modal.innerHTML = `
    <div class="modal-container">
      <div class="modal-header">
        <h3 class="modal-title"><i class="fa-solid fa-boxes-packing" style="color:var(--emerald);"></i> <span id="restock-title">Restock</span></h3>
        <button type="button" data-restock-close aria-label="Close" style="background:none; border:none; color:var(--text-muted); font-size:1.2rem; cursor:pointer;">&times;</button>
      </div>
      <form id="form-restock">
        <div class="modal-body">
          <input type="hidden" id="restock-med-id">
          <div class="form-row">
            <div class="form-group">
              <label for="restock-qty">Quantity received</label>
              <input type="number" id="restock-qty" min="1" step="1" value="50" required>
            </div>
            <div class="form-group">
              <label for="restock-expiry">Expiry date</label>
              <input type="date" id="restock-expiry" required>
            </div>
          </div>
          <div class="form-group">
            <label for="restock-batch">Batch number (optional)</label>
            <input type="text" id="restock-batch" placeholder="Leave blank to generate one">
          </div>
          <div class="form-group">
            <label for="restock-supplier">Supplier (optional)</label>
            <select id="restock-supplier"></select>
          </div>
        </div>
        <div class="modal-footer">
          <button type="button" class="btn btn-secondary" data-restock-close>Cancel</button>
          <button type="submit" class="btn btn-primary" id="restock-submit">Add Stock</button>
        </div>
      </form>
    </div>
  `;
  document.body.appendChild(modal);

  modal.querySelectorAll('[data-restock-close]').forEach(btn =>
    btn.addEventListener('click', () => modal.classList.remove('active')));

  modal.querySelector('#form-restock').addEventListener('submit', async (e) => {
    e.preventDefault();
    const submitBtn = document.getElementById('restock-submit');
    if (submitBtn.disabled) return;
    submitBtn.disabled = true;
    try {
      const qty = parseInt(document.getElementById('restock-qty').value, 10);
      await store.updateStock(document.getElementById('restock-med-id').value, qty, {
        expiryDate: document.getElementById('restock-expiry').value,
        batchNo: document.getElementById('restock-batch').value,
        supplier: document.getElementById('restock-supplier').value
      });
      showToast(`Added ${qty} units to stock.`, 'success');
      modal.classList.remove('active');
    } catch (err) {
      showToast(err.message || 'Could not add stock.', 'error');
    } finally {
      submitBtn.disabled = false;
    }
  });

  return modal;
}

function openRestockModal(med) {
  const modal = ensureRestockModal();
  modal.querySelector('#restock-title').textContent = `Restock: ${med.name}`;
  modal.querySelector('#restock-med-id').value = med.id;
  modal.querySelector('#restock-qty').value = 50;
  modal.querySelector('#restock-expiry').value = '';
  modal.querySelector('#restock-expiry').min = new Date().toISOString().slice(0, 10);
  modal.querySelector('#restock-batch').value = '';
  modal.querySelector('#restock-supplier').innerHTML =
    '<option value="">- No supplier -</option>' +
    store.getSuppliers().map(s => `<option value="${esc(s.id)}">${esc(s.name)}</option>`).join('');
  modal.classList.add('active');
}
