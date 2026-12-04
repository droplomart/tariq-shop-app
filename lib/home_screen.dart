import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'core.dart';
import 'escpos.dart';
import 'login_screen.dart';
import 'printer.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final printer = PrinterService.instance;

  List<Map<String, dynamic>> orders = [];
  Map<String, dynamic> store = {};
  int pendingCount = 0;
  bool storeOpen = true;
  String? error;
  bool loaded = false;
  bool polling = false;
  bool printerOk = true;
  DateTime? lastPoll;
  DateTime lastRing = DateTime(2000);
  final Set<int> seenPending = {};
  bool firstPoll = true;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable(); // keep screen on while this app is open
    _poll();
    timer = Timer.periodic(const Duration(seconds: 10), (_) => _poll());
  }

  @override
  void dispose() {
    timer?.cancel();
    WakelockPlus.disable();
    super.dispose();
  }

  void _ring() {
    lastRing = DateTime.now();
    try {
      FlutterRingtonePlayer().playNotification();
    } catch (_) {}
    HapticFeedback.vibrate();
  }

  // ===================== Poll server =====================

  Future<void> _poll() async {
    if (polling) return;
    polling = true;
    try {
      final d = toMap(await Api.get('poll'));
      store = toMap(d['store']);
      final list = toList(d['orders']).map(toMap).toList();
      pendingCount = toI(d['pending_count']);
      storeOpen = d['store_open'] != false;

      // New order sound
      var newOrder = false;
      for (final o in list) {
        if (o['status'] == 'pending' && !seenPending.contains(toI(o['id']))) {
          seenPending.add(toI(o['id']));
          if (!firstPoll) newOrder = true;
        }
      }
      firstPoll = false;
      if (newOrder) {
        _ring();
        if (mounted) showMsg(context, '🛒 New order received!');
      } else if (pendingCount > 0 &&
          DateTime.now().difference(lastRing).inSeconds >= 30) {
        _ring(); // keep reminding until the order is confirmed
      }

      if (mounted) {
        setState(() {
          orders = list;
          error = null;
          loaded = true;
          lastPoll = DateTime.now();
        });
      }

      // Auto print
      if (printer.autoPrint && printer.hasPrinter) {
        for (final o in toList(d['print_slips']).map(toMap)) {
          final ok = await _printSlip(o);
          if (!ok) break;
        }
        for (final o in toList(d['print_invoices']).map(toMap)) {
          final ok = await _printInvoice(o);
          if (!ok) break;
        }
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          loaded = true;
        });
      }
    } catch (_) {
      // ignore, try again in 10 seconds
    } finally {
      polling = false;
    }
  }

  // ===================== Printing =====================

  Future<bool> _printSlip(Map<String, dynamic> o) async {
    for (var i = 0; i < printer.slipCopies; i++) {
      final ok = await printer.printBytes(buildSlip(o, store, printer.cols));
      if (!ok) {
        _setPrinterOk(false);
        return false;
      }
    }
    _setPrinterOk(true);
    try {
      await Api.post('printed', {'id': o['id'], 'type': 'slip'});
    } catch (_) {}
    return true;
  }

  Future<bool> _printInvoice(Map<String, dynamic> o) async {
    final ok = await printer.printBytes(buildInvoice(o, store, printer.cols));
    _setPrinterOk(ok);
    if (!ok) return false;
    try {
      await Api.post('printed', {'id': o['id'], 'type': 'invoice'});
    } catch (_) {}
    return true;
  }

  void _setPrinterOk(bool ok) {
    if (mounted && printerOk != ok) setState(() => printerOk = ok);
  }

  Future<void> _reprint(int id, bool invoice) async {
    if (!printer.hasPrinter) {
      showMsg(context, 'Select a printer first');
      return _openSettings();
    }
    try {
      final d = toMap(await Api.get('order', {'id': id}));
      final o = toMap(d['order']);
      store = toMap(d['store']);
      final ok = invoice ? await _printInvoice(o) : await _printSlip(o);
      if (mounted) {
        showMsg(context, ok ? 'Printed' : 'Printer not connected. Check Bluetooth and paper.');
      }
    } on ApiException catch (e) {
      if (mounted) showMsg(context, e.message);
    }
  }

  Future<void> _confirm(int id) async {
    try {
      await Api.post('confirm', {'id': id});
      if (mounted) showMsg(context, 'Order confirmed');
      _poll();
    } on ApiException catch (e) {
      if (mounted) showMsg(context, e.message);
    }
  }

  Future<void> _logout() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Logout?'),
        content: const Text('New orders will not print until you login again.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false), child: const Text('No')),
          TextButton(
              onPressed: () => Navigator.pop(c, true), child: const Text('Logout')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await Api.post('logout');
    } catch (_) {}
    await Api.saveToken(null);
    if (!mounted) return;
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => const LoginScreen()));
  }

  // ===================== Printer settings =====================

  Future<void> _openSettings() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _PrinterSheet(),
    );
    if (mounted) setState(() {});
  }

  // ===================== Order details =====================

  Future<void> _openOrder(Map<String, dynamic> o) async {
    final id = toI(o['id']);
    Map<String, dynamic>? full;
    try {
      full = toMap(toMap(await Api.get('order', {'id': id}))['order']);
    } on ApiException catch (e) {
      if (mounted) showMsg(context, e.message);
      return;
    }
    if (!mounted) return;
    final items = toList(full['items']).map(toMap).toList();
    final cur = toS(store['currency']).isEmpty ? 'AED' : toS(store['currency']);
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        builder: (_, sc) => ListView(
          controller: sc,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Text('#${toS(full!['order_no'])}',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            Text(toS(full['status_text']),
                style: TextStyle(color: statusColor(toS(full['status'])), fontWeight: FontWeight.bold)),
            const Divider(height: 24),
            Text(toS(full['customer']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Text(toS(full['customer_phone'])),
            const SizedBox(height: 4),
            Text(toS(full['address'])),
            if (toS(full['note']).isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: Colors.orange.shade50, borderRadius: BorderRadius.circular(8)),
                child: Text('Note: ${toS(full['note'])}'),
              ),
            ],
            const Divider(height: 24),
            ...items.map((i) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                            color: Colors.green.shade50, borderRadius: BorderRadius.circular(6)),
                        child: Text('${toI(i['qty'])}x',
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text('${toS(i['name'])}  ${toS(i['unit'])}',
                              style: const TextStyle(fontSize: 15))),
                      Text(n2(toD(i['total']))),
                    ],
                  ),
                )),
            const Divider(height: 24),
            _sumRow('Delivery', n2(toD(full['delivery_fee']))),
            _sumRow('Total', '$cur ${n2(toD(full['total']))}', bold: true),
            _sumRow('VAT included', n2(toD(full['vat_amount']))),
            if (toS(full['invoice_no']).isNotEmpty) _sumRow('Invoice', toS(full['invoice_no'])),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(c);
                      _reprint(id, false);
                    },
                    icon: const Icon(Icons.receipt),
                    label: const Text('Print slip'),
                  ),
                ),
                if (toS(full['invoice_no']).isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(c);
                        _reprint(id, true);
                      },
                      icon: const Icon(Icons.receipt_long),
                      label: const Text('Print invoice'),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sumRow(String a, String b, {bool bold = false}) {
    final s = TextStyle(fontSize: bold ? 17 : 14, fontWeight: bold ? FontWeight.bold : FontWeight.normal);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [Expanded(child: Text(a, style: s)), Text(b, style: s)]),
    );
  }

  // ===================== UI =====================

  @override
  Widget build(BuildContext context) {
    final printerColor = !printer.hasPrinter
        ? Colors.amber
        : (printerOk ? Colors.greenAccent : Colors.redAccent);

    return Scaffold(
      appBar: AppBar(
        title: Text(toS(store['name']).isEmpty ? 'THG Shop' : toS(store['name']),
            overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Printer',
            onPressed: _openSettings,
            icon: Icon(printer.hasPrinter ? Icons.print : Icons.print_disabled,
                color: printerColor),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _poll,
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            tooltip: 'Logout',
            onPressed: _logout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: !loaded
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _poll,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (error != null)
                    _banner(Colors.red, Icons.wifi_off, '$error — retrying every 10 seconds'),
                  if (!printer.hasPrinter)
                    _banner(Colors.amber.shade800, Icons.print_disabled,
                        'No printer selected. Tap here to set up.',
                        onTap: _openSettings),
                  if (printer.hasPrinter && !printerOk)
                    _banner(Colors.red, Icons.print_disabled,
                        'Printer problem! Check that it is ON, near the phone and has paper. Orders will print when it is back.',
                        onTap: _openSettings),
                  if (printer.hasPrinter && !printer.autoPrint)
                    _banner(Colors.orange, Icons.pause_circle, 'Auto print is OFF',
                        onTap: _openSettings),
                  if (!storeOpen)
                    _banner(Colors.grey.shade700, Icons.store, 'Store is closed in the app now'),

                  // Big counter
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: pendingCount > 0 ? Colors.red : const Color(0xFF16A34A),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Icon(pendingCount > 0 ? Icons.notifications_active : Icons.check_circle,
                            color: Colors.white, size: 36),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            pendingCount > 0
                                ? '$pendingCount NEW ORDER${pendingCount > 1 ? 'S' : ''}'
                                : 'No new orders',
                            style: const TextStyle(
                                color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (lastPoll != null)
                          Text(
                            'Updated\n${fmtTime(lastPoll!.toIso8601String())}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(color: Colors.white70, fontSize: 12),
                          ),
                      ],
                    ),
                  ),

                  if (orders.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 60),
                      child: Column(
                        children: [
                          Icon(Icons.inbox_outlined, size: 64, color: Colors.grey.shade400),
                          const SizedBox(height: 8),
                          Text('Waiting for orders...',
                              style: TextStyle(color: Colors.grey.shade600, fontSize: 16)),
                        ],
                      ),
                    ),

                  ...orders.map(_orderCard),
                ],
              ),
            ),
    );
  }

  Widget _banner(Color c, IconData icon, String text, {VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              Icon(icon, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      );

  Widget _orderCard(Map<String, dynamic> o) {
    final status = toS(o['status']);
    final id = toI(o['id']);
    final isNew = status == 'pending';
    final done = status == 'delivered' || status == 'cancelled';
    final cur = toS(store['currency']).isEmpty ? 'AED' : toS(store['currency']);

    return Opacity(
      opacity: done ? 0.55 : 1,
      child: Card(
        elevation: 0,
        color: Colors.white,
        margin: const EdgeInsets.only(bottom: 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: isNew ? Colors.red : Colors.transparent, width: 2),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openOrder(o),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('#${toS(o['order_no'])}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: statusColor(status).withAlpha(30),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(toS(o['status_text']),
                          style: TextStyle(
                              color: statusColor(status), fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${toS(o['customer'])}  •  ${toI(o['item_count'])} items  •  ${fmtTime(toS(o['created_at']))}',
                  style: TextStyle(color: Colors.grey.shade700),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text('$cur ${n2(toD(o['total']))}',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 8),
                    if (o['cod'] == true)
                      Text('COD', style: TextStyle(color: Colors.orange.shade800, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    if (toS(o['rider_name']).isNotEmpty)
                      Text('🛵 ${toS(o['rider_name'])}', style: TextStyle(color: Colors.grey.shade700)),
                  ],
                ),
                if (toS(o['invoice_no']).isNotEmpty)
                  Text('Invoice ${toS(o['invoice_no'])}',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (isNew)
                      Expanded(
                        child: SizedBox(
                          height: 46,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            onPressed: () => _confirm(id),
                            icon: const Icon(Icons.check),
                            label: const Text('CONFIRM', style: TextStyle(fontSize: 16)),
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Print slip',
                      onPressed: () => _reprint(id, false),
                      icon: const Icon(Icons.receipt),
                    ),
                    if (toS(o['invoice_no']).isNotEmpty)
                      IconButton.outlined(
                        tooltip: 'Print invoice',
                        onPressed: () => _reprint(id, true),
                        icon: const Icon(Icons.receipt_long),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ===================== Printer settings sheet =====================

class _PrinterSheet extends StatefulWidget {
  const _PrinterSheet();

  @override
  State<_PrinterSheet> createState() => _PrinterSheetState();
}

class _PrinterSheetState extends State<_PrinterSheet> {
  final printer = PrinterService.instance;
  List<dynamic> devices = [];
  bool loading = true;
  String? error;
  bool testing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final list = await printer.pairedPrinters();
      if (mounted) setState(() => devices = list);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _test() async {
    setState(() => testing = true);
    final ok = await printer.printBytes(buildTest(printer.cols, 'Tariq Hussan Grocery'));
    if (mounted) {
      setState(() => testing = false);
      showMsg(context, ok ? 'Test printed ✓' : 'Could not print. Is the printer ON and paired?');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Printer settings',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text('First pair the printer in phone Settings → Bluetooth, then choose it here.',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
              const SizedBox(height: 12),

              if (loading)
                const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
              else if (error != null)
                Text(error!, style: const TextStyle(color: Colors.red))
              else if (devices.isEmpty)
                const Text('No paired Bluetooth devices found.')
              else
                ...devices.map((dv) {
                  final mac = toS(dv.macAdress);
                  final name = toS(dv.name).isEmpty ? mac : toS(dv.name);
                  final sel = mac == printer.mac;
                  return Card(
                    elevation: 0,
                    color: sel ? Colors.green.shade50 : Colors.grey.shade100,
                    child: ListTile(
                      leading: Icon(sel ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: sel ? Colors.green : null),
                      title: Text(name),
                      subtitle: Text(mac),
                      onTap: () async {
                        await printer.savePrinter(mac, name);
                        if (mounted) setState(() {});
                      },
                    ),
                  );
                }),
              TextButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh list'),
              ),
              const Divider(height: 24),

              const Text('Paper width', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 32, label: Text('58 mm')),
                  ButtonSegment(value: 48, label: Text('80 mm')),
                ],
                selected: {printer.cols},
                onSelectionChanged: (s) async {
                  await printer.saveOptions(newCols: s.first);
                  if (mounted) setState(() {});
                },
              ),
              const SizedBox(height: 12),

              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto print new orders'),
                subtitle: const Text('Slip on new order, tax invoice when the rider picks up'),
                value: printer.autoPrint,
                onChanged: (v) async {
                  await printer.saveOptions(newAuto: v);
                  if (mounted) setState(() {});
                },
              ),

              Row(
                children: [
                  const Expanded(child: Text('Order slip copies')),
                  SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 1, label: Text('1')),
                      ButtonSegment(value: 2, label: Text('2')),
                    ],
                    selected: {printer.slipCopies},
                    onSelectionChanged: (s) async {
                      await printer.saveOptions(newCopies: s.first);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),

              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  onPressed: (!printer.hasPrinter || testing) ? null : _test,
                  icon: testing
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.print),
                  label: const Text('Test print'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
