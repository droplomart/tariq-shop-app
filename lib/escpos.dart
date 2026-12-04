import 'core.dart';

/// Small ESC/POS builder (works with most 58mm / 80mm thermal printers)
class EscPos {
  final int cols; // 32 for 58mm, 48 for 80mm
  final List<int> bytes = [];

  EscPos(this.cols) {
    bytes.addAll([0x1B, 0x40]); // initialize
  }

  // Printers can't print Arabic/Bangla in text mode: keep only plain letters
  static String clean(String s) {
    final b = StringBuffer();
    for (final c in s.runes) {
      if (c == 10 || (c >= 32 && c < 127)) {
        b.writeCharCode(c);
      } else if (c == 0x2022 || c == 0x2013 || c == 0x2014) {
        b.write('-');
      } else if (c == 0x00D7) {
        b.write('x');
      }
    }
    return b.toString();
  }

  static List<String> wrap(String s, int width) {
    final out = <String>[];
    for (final para in clean(s).split('\n')) {
      var line = '';
      for (var word in para.split(' ')) {
        if (word.isEmpty) continue;
        while (word.length > width) {
          if (line.isNotEmpty) {
            out.add(line);
            line = '';
          }
          out.add(word.substring(0, width));
          word = word.substring(width);
        }
        if (line.isEmpty) {
          line = word;
        } else if (line.length + 1 + word.length <= width) {
          line = '$line $word';
        } else {
          out.add(line);
          line = word;
        }
      }
      out.add(line);
    }
    return out;
  }

  void _align(int a) => bytes.addAll([0x1B, 0x61, a]);
  void _bold(bool on) => bytes.addAll([0x1B, 0x45, on ? 1 : 0]);
  void _size(int s) => bytes.addAll([0x1D, 0x21, s]);

  void feed([int n = 1]) => bytes.addAll([0x1B, 0x64, n]);

  void cut() {
    feed(4);
    bytes.addAll([0x1D, 0x56, 0x42, 0x00]); // ignored by printers without cutter
  }

  /// a: 0 left, 1 center, 2 right
  /// big: double width + height, tall: double height only
  void text(String s,
      {int a = 0, bool b = false, bool big = false, bool tall = false}) {
    _align(a);
    _bold(b);
    _size(big ? 0x11 : (tall ? 0x01 : 0x00));
    final width = big ? cols ~/ 2 : cols;
    for (final l in wrap(s, width)) {
      bytes.addAll(l.codeUnits);
      bytes.add(0x0A);
    }
    _size(0);
    _bold(false);
    _align(0);
  }

  /// Prints a line exactly as given (keeps spaces for columns)
  void raw(String s, {bool b = false, bool tall = false}) {
    _align(0);
    _bold(b);
    _size(tall ? 0x01 : 0x00);
    final t = clean(s);
    bytes.addAll((t.length > cols ? t.substring(0, cols) : t).codeUnits);
    bytes.add(0x0A);
    _size(0);
    _bold(false);
  }

  void line([String ch = '-']) => text(ch * cols);

  /// "- - - - -" line like the shop receipt
  void dashes() => raw(('- ' * cols).substring(0, cols));

  /// Left text and right text on one line
  void row(String left, String right, {bool b = false, bool tall = false}) {
    final r = clean(right);
    final space = cols - r.length - 1;
    if (space < 8) {
      text(left, b: b, tall: tall);
      text(r, a: 2, b: b, tall: tall);
      return;
    }
    final lines = wrap(left, space);
    for (var i = 0; i < lines.length; i++) {
      if (i == lines.length - 1) {
        raw(lines[i].padRight(cols - r.length) + r, b: b, tall: tall);
      } else {
        raw(lines[i], b: b, tall: tall);
      }
    }
  }

  // ---- 4 columns: Description | Qty | Price | Amount ----
  int get _qW => cols >= 48 ? 5 : 4;
  int get _pW => cols >= 48 ? 10 : 7;
  int get _aW => cols >= 48 ? 11 : 8;
  int get _nW => cols - _qW - _pW - _aW;

  void itemHeader() {
    raw('Description'.padRight(_nW) +
        'Qty'.padLeft(_qW) +
        'Price'.padLeft(_pW) +
        'Amount'.padLeft(_aW));
  }

  void item(String name, String qty, String price, String amount) {
    final lines = wrap(name, _nW - 1);
    for (var i = 0; i < lines.length - 1; i++) {
      raw(lines[i]);
    }
    raw(lines.last.padRight(_nW) +
        clean(qty).padLeft(_qW) +
        clean(price).padLeft(_pW) +
        clean(amount).padLeft(_aW));
  }
}

String _cur(Map<String, dynamic> store) =>
    toS(store['currency']).isEmpty ? 'AED' : toS(store['currency']);

/// "Fri.  04/12/2026 12:05" (like the shop receipt)
String _invDate(String s) {
  final d = DateTime.tryParse(s.trim());
  if (d == null) return s;
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  String two(int v) => v.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]}.  ${two(d.day)}/${two(d.month)}/${d.year} '
      '${two(d.hour)}:${two(d.minute)}';
}

/// Rider name, whether the API sends it as text or as {name: ...}
String _riderName(Map<String, dynamic> o) {
  for (final k in ['rider_name', 'rider']) {
    final v = o[k];
    if (v is Map) {
      final n = toS(v['name']);
      if (n.isNotEmpty) return n;
    } else if (v != null && toS(v).isNotEmpty) {
      return toS(v);
    }
  }
  return '';
}

// ===================== ORDER SLIP (for packing) =====================

List<int> buildSlip(Map<String, dynamic> o, Map<String, dynamic> store, int cols) {
  final p = EscPos(cols);
  final cur = _cur(store);
  final items = toList(o['items']).map(toMap).toList();
  final cod = toS(o['payment_method']) == 'cod' && toS(o['payment_status']) != 'paid';

  p.text(toS(store['name']).toUpperCase(), a: 1, b: true);
  p.text('** NEW ONLINE ORDER **', a: 1, b: true, tall: true);
  p.text('#${toS(o['order_no'])}', a: 1, b: true, big: true);
  p.text(fmtReceiptDate(toS(o['created_at'])), a: 1);
  p.line();

  p.text('Customer: ${toS(o['customer'])}', b: true);
  p.text('Phone: ${toS(o['customer_phone'])}');
  p.text('Address:');
  p.text(toS(o['address']));
  p.line();

  for (final i in items) {
    final unit = toS(i['unit']);
    p.row('${toI(i['qty'])} x ${toS(i['name'])}', n2(toD(i['total'])), b: true);
    if (unit.isNotEmpty) p.text('    ($unit @ ${n2(toD(i['price']))})');
  }
  p.line();

  p.row('Subtotal', n2(toD(o['subtotal'])));
  p.row('Delivery', toD(o['delivery_fee']) == 0 ? 'FREE' : n2(toD(o['delivery_fee'])));
  p.row('TOTAL', '$cur ${n2(toD(o['total']))}', b: true, tall: true);
  p.line();

  if (cod) {
    p.text('CASH ON DELIVERY', a: 1, b: true);
    p.text('COLLECT $cur ${n2(toD(o['total']))}', a: 1, b: true, tall: true);
  } else {
    p.text('PAID', a: 1, b: true, tall: true);
  }

  final note = toS(o['note']);
  if (note.isNotEmpty) {
    p.line();
    p.text('NOTE:', b: true);
    p.text(note);
  }

  p.line();
  p.text('Rider will show this order no.', a: 1);
  p.cut();
  return p.bytes;
}

// ===================== TAX INVOICE (goes in the bag) =====================
// Same layout as the shop's own receipt

List<int> buildInvoice(Map<String, dynamic> o, Map<String, dynamic> store, int cols) {
  final p = EscPos(cols);
  final items = toList(o['items']).map(toMap).toList();
  final total = toD(o['total']);
  final fee = toD(o['delivery_fee']);
  final vat = toD(o['vat_amount']);
  final net = toD(o['vat_net']) > 0 ? toD(o['vat_net']) : total - vat;
  final rate = toD(o['vat_rate']) > 0 ? toD(o['vat_rate']) : 5.0;
  final cod = toS(o['payment_method']) == 'cod';

  // ---- Header ----
  p.text('TAX INVOICE', a: 1, b: true);
  p.text(toS(store['name']).toUpperCase(), a: 1, b: true);
  if (toS(store['address']).isNotEmpty) {
    p.text(toS(store['address']).toUpperCase(), a: 1);
  }
  if (toS(store['phone']).isNotEmpty) p.text('MOB: ${toS(store['phone'])}', a: 1);
  p.text('TRN:${toS(store['trn'])}', a: 1);

  // ---- Invoice info ----
  p.row('INVOICE NO', toS(o['invoice_no']), b: true);
  p.raw('Order: ${toS(o['order_no'])}');
  final rider = _riderName(o);
  if (rider.isNotEmpty) p.raw('Rider: $rider');

  // ---- Items ----
  p.itemHeader();
  p.dashes();
  var count = 0;
  for (final i in items) {
    final q = toI(i['qty']);
    count += q;
    final unit = toS(i['unit']);
    final name = unit.isEmpty ? toS(i['name']) : '${toS(i['name'])} $unit';
    p.item(name, '$q', n2(toD(i['price'])), n2(toD(i['total'])));
  }
  if (fee > 0) {
    count += 1;
    p.item('Delivery', '1', n2(fee), n2(fee));
  }
  p.row('Subtotal', n2(total));
  p.dashes();

  // ---- VAT + total ----
  p.row('VAT Net sales', n2(net));
  final vatLeft = 'VAT'.padRight(cols ~/ 2 - 2) + '${n2(rate)}%';
  p.row(vatLeft, n2(vat));
  p.row('Item', '$count');
  p.row('TOTAL', n2(total), b: true, tall: true);
  p.row(cod ? 'CASH' : 'CARD', n2(total));
  p.raw(_invDate(toS(o['invoice_at']).isNotEmpty
      ? toS(o['invoice_at'])
      : toS(o['created_at'])));

  // ---- Customer ----
  p.text('Customer: ${toS(o['customer'])}');
  if (toS(o['customer_phone']).isNotEmpty) p.text(toS(o['customer_phone']));
  if (toS(o['address']).isNotEmpty) p.text(toS(o['address']));

  p.text('***** THANK YOU *****', a: 1, b: true);
  p.cut();
  return p.bytes;
}

// ===================== TEST PRINT =====================

List<int> buildTest(int cols, String storeName) {
  final p = EscPos(cols);
  p.text(storeName.toUpperCase(), a: 1, b: true);
  p.text('PRINTER TEST', a: 1, b: true, big: true);
  p.line();
  p.row('Paper width', cols == 32 ? '58mm' : '80mm');
  p.row('Characters per line', '$cols');
  p.line('=');
  p.text('If this line is not cut off, the paper size is correct.');
  p.text('Big text', b: true, big: true);
  p.text('Tall text', b: true, tall: true);
  p.text('Normal text');
  p.text('OK', a: 1, b: true, big: true);
  p.cut();
  return p.bytes;
}
