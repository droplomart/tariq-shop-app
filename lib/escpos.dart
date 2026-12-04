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

  void line([String ch = '-']) => text(ch * cols);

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
        text(lines[i].padRight(cols - r.length) + r, b: b, tall: tall);
      } else {
        text(lines[i], b: b, tall: tall);
      }
    }
  }
}

String _cur(Map<String, dynamic> store) =>
    toS(store['currency']).isEmpty ? 'AED' : toS(store['currency']);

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

List<int> buildInvoice(Map<String, dynamic> o, Map<String, dynamic> store, int cols) {
  final p = EscPos(cols);
  final cur = _cur(store);
  final items = toList(o['items']).map(toMap).toList();
  var qty = 0;
  for (final i in items) {
    qty += toI(i['qty']);
  }
  final cod = toS(o['payment_method']) == 'cod';
  final paid = toS(o['payment_status']) == 'paid';

  p.text('TAX INVOICE', a: 1, b: true, big: true);
  p.text(toS(store['name']).toUpperCase(), a: 1, b: true);
  if (toS(store['address']).isNotEmpty) p.text(toS(store['address']).toUpperCase(), a: 1);
  if (toS(store['phone']).isNotEmpty) p.text('MOB: ${toS(store['phone'])}', a: 1);
  p.text('TRN: ${toS(store['trn'])}', a: 1, b: true);
  p.line();

  p.row('Invoice No', toS(o['invoice_no']), b: true);
  p.row('Date', fmtReceiptDate(toS(o['invoice_at'])));
  p.row('Order', '#${toS(o['order_no'])}');
  p.row('Customer', toS(o['customer']));
  p.line();

  p.row('Description', 'Amount', b: true);
  p.line();
  for (final i in items) {
    p.text(toS(i['name']));
    p.row('  ${toI(i['qty'])} x ${n2(toD(i['price']))}', n2(toD(i['total'])));
  }
  if (toD(o['delivery_fee']) > 0) {
    p.row('Delivery charge', n2(toD(o['delivery_fee'])));
  }
  p.line();

  p.row('Subtotal', n2(toD(o['total'])));
  p.line();
  p.row('VAT Net sales', n2(toD(o['vat_net'])));
  p.row('VAT ${n2(toD(o['vat_rate']))}%', n2(toD(o['vat_amount'])));
  p.row('Item', '$qty');
  p.row('TOTAL', '$cur ${n2(toD(o['total']))}', b: true, tall: true);
  p.row(cod ? 'CASH ON DELIVERY' : 'CARD', paid ? 'PAID' : 'TO COLLECT');
  p.line();

  p.text('Prices include VAT', a: 1);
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
