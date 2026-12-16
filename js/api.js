/**
 * Curis Health - Supabase data access (live mode)
 *
 * Only used when a REAL account is signed in. Demo mode keeps using localStorage.
 * Every function here returns data in the same shape the UI already expects
 * (camelCase fields), so the view modules do not need to know about database columns.
 *
 * Security notes:
 *  - Prices, totals and stock are decided by the database (complete_sale function),
 *    never by values sent from the browser.
 *  - Row-level security still decides who can read or write each table.
 */

import { supabase, isSupabaseReady } from './supabase-client.js';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const todayISO = () => new Date().toISOString().slice(0, 10);

/** Turn a Supabase/Postgres error into a short message a user can act on. */
export function friendlyError(error) {
  if (!error) return 'Unknown error';
  const msg = error.message || String(error);
  if (error.code === '42501' || /row-level security|permission denied/i.test(msg)) {
    return 'You do not have permission to do that.';
  }
  if (error.code === '23505') return 'That record already exists (duplicate value, for example SKU or batch number).';
  if (error.code === '23503') return 'This record is linked to other data and cannot be changed that way.';
  if (error.code === '23514') return 'One of the values is not allowed (check prices, quantities and dates).';
  if (error.code === 'PGRST204' || /schema cache/i.test(msg)) {
    return 'The database structure was just updated. Wait a minute and refresh the page.';
  }
  return msg;
}

function ensureReady() {
  if (!isSupabaseReady() || !supabase) {
    throw new Error('Database connection is not available.');
  }
}

function check(error) {
  if (error) {
    console.error('[API]', error);
    throw new Error(friendlyError(error));
  }
}

const PAYMENT_TO_DB = {
  'Cash': 'cash',
  'Mobile Money (MPesa)': 'mpesa',
  'Credit / Debit Card': 'card',
  'Insurance Claim': 'other'
};
const PAYMENT_TO_LABEL = {
  cash: 'Cash',
  mpesa: 'Mobile Money (MPesa)',
  card: 'Credit / Debit Card',
  other: 'Insurance / Other'
};

export function paymentToDb(label) {
  return PAYMENT_TO_DB[label] || 'other';
}

// ---------------------------------------------------------------------------
// Mappers: database row -> UI object
// ---------------------------------------------------------------------------

export function mapMedicineRow(row, today = todayISO()) {
  const batches = Array.isArray(row.batches) ? row.batches : [];
  const usable = batches
    .filter((b) => b.quantity > 0 && b.expiry_date >= today)
    .sort((a, b) => a.expiry_date.localeCompare(b.expiry_date));
  const expiredQuantity = batches
    .filter((b) => b.expiry_date < today)
    .reduce((sum, b) => sum + (b.quantity || 0), 0);
  const next = usable[0];

  return {
    id: row.id,
    name: row.name,
    category: row.category?.name || 'Uncategorized',
    sku: row.sku || '-',
    stock: usable.reduce((sum, b) => sum + b.quantity, 0),
    expiredQuantity,
    minReorderLevel: row.reorder_level,
    unitPrice: Number(row.unit_price),
    costPrice: 0, // not stored in the database
    batchNo: next?.batch_number || '-',
    expiryDate: next?.expiry_date || '-',
    supplier: next?.supplier?.company_name || '-',
    description: row.description || ''
  };
}

export function mapSupplierRow(row) {
  return {
    id: row.id,
    name: row.company_name,
    contactPerson: row.contact_person || '-',
    phone: row.phone || '-',
    email: row.email || '-',
    leadTimeDays: null, // not stored in the database
    rating: null // not stored in the database
  };
}

export function mapSaleRow(row, fallbackProcessedBy = '') {
  const created = new Date(row.created_at);
  const items = (row.items || []).map((it) => {
    const qty = Number(it.quantity);
    const price = Number(it.unit_price);
    return {
      medicineId: it.medicine_id,
      medicineName: it.medicine?.name || 'Medicine',
      qty,
      price,
      total: it.subtotal != null ? Number(it.subtotal) : Math.round(qty * price * 100) / 100
    };
  });

  return {
    id: row.id,
    receiptNo: row.sale_number,
    date: created.toLocaleDateString('en-CA'),
    time: created.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }),
    patientName: row.patient?.full_name || 'Walk-in Customer',
    prescriptionId: row.prescription_id || null,
    items,
    subtotal: Number(row.subtotal),
    discount: Number(row.discount_amount),
    tax: Number(row.tax_amount),
    totalAmount: Number(row.total_amount),
    paymentMethod: PAYMENT_TO_LABEL[row.payment_method] || row.payment_method,
    paymentStatus: row.status === 'completed' ? 'Paid' : 'Cancelled',
    processedBy: row.staff?.full_name || fallbackProcessedBy || 'Staff'
  };
}

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

export async function fetchMedicines() {
  ensureReady();
  const { data, error } = await supabase
    .from('medicines')
    .select(`
      id, name, description, unit_price, reorder_level, sku,
      category:categories(name),
      batches:inventory_batches(batch_number, quantity, expiry_date, supplier:suppliers(company_name))
    `)
    .eq('status', 'active')
    .order('name');
  check(error);
  const today = todayISO();
  return (data || []).map((row) => mapMedicineRow(row, today));
}

export async function fetchSuppliers() {
  ensureReady();
  const { data, error } = await supabase
    .from('suppliers')
    .select('id, company_name, contact_person, phone, email')
    .eq('status', 'active')
    .order('company_name');
  check(error);
  return (data || []).map(mapSupplierRow);
}

const SALE_SELECT = `
  id, sale_number, subtotal, tax_amount, discount_amount, total_amount,
  payment_method, status, created_at, prescription_id,
  patient:patients(full_name),
  staff:staff(full_name),
  items:sale_items(medicine_id, quantity, unit_price, subtotal, medicine:medicines(name))
`;

export async function fetchSales(fallbackProcessedBy = '') {
  ensureReady();
  const { data, error } = await supabase
    .from('sales')
    .select(SALE_SELECT)
    .order('created_at', { ascending: false })
    .limit(200);
  check(error);
  return (data || []).map((row) => mapSaleRow(row, fallbackProcessedBy));
}

export async function fetchSaleById(id, fallbackProcessedBy = '') {
  ensureReady();
  const { data, error } = await supabase.from('sales').select(SALE_SELECT).eq('id', id).single();
  check(error);
  return mapSaleRow(data, fallbackProcessedBy);
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

async function getOrCreateCategoryId(name) {
  const clean = String(name || '').trim();
  if (!clean) return null;

  const found = await supabase.from('categories').select('id').eq('name', clean).maybeSingle();
  check(found.error);
  if (found.data) return found.data.id;

  const created = await supabase.from('categories').insert({ name: clean }).select('id').single();
  check(created.error);
  return created.data.id;
}

function resolveSupplierId(value, suppliers) {
  if (!value) return null;
  const match = (suppliers || []).find((s) => s.id === value || s.name === value);
  return match ? match.id : null;
}

function defaultBatchNumber() {
  const d = new Date();
  const stamp = `${d.getFullYear()}${String(d.getMonth() + 1).padStart(2, '0')}${String(d.getDate()).padStart(2, '0')}`;
  return `BT-${stamp}-${Math.floor(1000 + Math.random() * 9000)}`;
}

function validateBatch({ quantity, expiryDate }) {
  if (!Number.isInteger(quantity) || quantity <= 0) {
    throw new Error('Quantity must be a whole number greater than zero.');
  }
  if (!expiryDate) {
    throw new Error('Expiry date is required for stock.');
  }
  if (expiryDate < todayISO()) {
    throw new Error('Expiry date cannot be in the past.');
  }
}

/** Add stock as a new batch (this is how "restock" works in the database). */
export async function addBatch({ medicineId, quantity, expiryDate, batchNo, supplierValue }, suppliers = []) {
  ensureReady();
  const qty = parseInt(quantity, 10);
  validateBatch({ quantity: qty, expiryDate });

  const { error } = await supabase.from('inventory_batches').insert({
    medicine_id: medicineId,
    supplier_id: resolveSupplierId(supplierValue, suppliers),
    batch_number: (batchNo || '').trim() || defaultBatchNumber(),
    quantity: qty,
    expiry_date: expiryDate
  });
  check(error);
}

export async function createMedicine(d, suppliers = []) {
  ensureReady();

  const name = String(d.name || '').trim();
  if (!name) throw new Error('Medicine name is required.');

  const price = Number(d.unitPrice);
  if (!(price >= 0)) throw new Error('Selling price must be zero or more.');

  const reorder = parseInt(d.minReorderLevel, 10);
  const stock = parseInt(d.stock, 10) || 0;
  if (stock < 0) throw new Error('Initial stock cannot be negative.');
  if (stock > 0) validateBatch({ quantity: stock, expiryDate: d.expiryDate });

  const categoryId = await getOrCreateCategoryId(d.category);

  const med = await supabase
    .from('medicines')
    .insert({
      name,
      description: (d.description || '').trim() || null,
      unit_price: price,
      reorder_level: Number.isInteger(reorder) && reorder >= 0 ? reorder : 10,
      sku: (d.sku || '').trim() || null,
      category_id: categoryId
    })
    .select('id, name')
    .single();
  check(med.error);

  if (stock > 0) {
    try {
      await addBatch(
        { medicineId: med.data.id, quantity: stock, expiryDate: d.expiryDate, supplierValue: d.supplier },
        suppliers
      );
    } catch (err) {
      // Do not leave a medicine without its stock batch behind
      await supabase.from('medicines').delete().eq('id', med.data.id);
      throw err;
    }
  }

  return { id: med.data.id, name: med.data.name };
}

/**
 * Process a sale in the database (stock, sale and items change together or not at all).
 * Returns the finished sale in the shape the receipt screen expects.
 */
export async function completeSale({ items, patientId = null, paymentMethodLabel, discount = 0, taxRate = 0 }, fallbackProcessedBy = '') {
  ensureReady();
  if (!Array.isArray(items) || items.length === 0) {
    throw new Error('Cart is empty.');
  }

  const lines = items.map((i) => ({ medicine_id: i.medicineId, quantity: Math.trunc(Number(i.qty)) }));
  if (lines.some((l) => !l.medicine_id || !(l.quantity > 0))) {
    throw new Error('Every item needs a medicine and a quantity above zero.');
  }

  const { data: saleId, error } = await supabase.rpc('complete_sale', {
    p_items: lines,
    p_patient_id: patientId,
    p_payment_method: paymentToDb(paymentMethodLabel),
    p_discount: discount,
    p_tax_rate: taxRate
  });
  check(error);

  return fetchSaleById(saleId, fallbackProcessedBy);
}
