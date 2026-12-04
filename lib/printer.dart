import 'dart:async';

import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the chosen Bluetooth printer and sends bytes to it
class PrinterService {
  PrinterService._();
  static final PrinterService instance = PrinterService._();

  String? mac;
  String? name;
  int cols = 32; // 32 = 58mm paper, 48 = 80mm paper
  bool autoPrint = true;
  int slipCopies = 1;

  Future<void> _queue = Future.value();

  bool get hasPrinter => mac != null && mac!.isNotEmpty;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    mac = p.getString('printer_mac');
    name = p.getString('printer_name');
    cols = p.getInt('printer_cols') ?? 32;
    autoPrint = p.getBool('auto_print') ?? true;
    slipCopies = p.getInt('slip_copies') ?? 1;
  }

  Future<void> savePrinter(String newMac, String newName) async {
    mac = newMac;
    name = newName;
    final p = await SharedPreferences.getInstance();
    await p.setString('printer_mac', newMac);
    await p.setString('printer_name', newName);
    try {
      await PrintBluetoothThermal.disconnect;
    } catch (_) {}
  }

  Future<void> saveOptions({int? newCols, bool? newAuto, int? newCopies}) async {
    final p = await SharedPreferences.getInstance();
    if (newCols != null) {
      cols = newCols;
      await p.setInt('printer_cols', newCols);
    }
    if (newAuto != null) {
      autoPrint = newAuto;
      await p.setBool('auto_print', newAuto);
    }
    if (newCopies != null) {
      slipCopies = newCopies;
      await p.setInt('slip_copies', newCopies);
    }
  }

  /// Android 12+ needs these permissions for Bluetooth
  Future<bool> ensurePermissions() async {
    final res = await [
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
    ].request();
    return res.values.every((s) => s.isGranted || s.isLimited);
  }

  /// Printers already paired in the phone's Bluetooth settings
  Future<List<BluetoothInfo>> pairedPrinters() async {
    await ensurePermissions();
    final on = await PrintBluetoothThermal.bluetoothEnabled;
    if (!on) throw Exception('Please turn on Bluetooth');
    return await PrintBluetoothThermal.pairedBluetooths;
  }

  Future<bool> isConnected() async {
    try {
      return await PrintBluetoothThermal.connectionStatus;
    } catch (_) {
      return false;
    }
  }

  /// Prints one job at a time. Returns true only if the printer accepted it.
  Future<bool> printBytes(List<int> bytes) {
    final done = Completer<bool>();
    _queue = _queue.then((_) async {
      done.complete(await _print(bytes));
    }).catchError((_) {
      if (!done.isCompleted) done.complete(false);
    });
    return done.future;
  }

  Future<bool> _print(List<int> bytes) async {
    if (!hasPrinter) return false;
    try {
      var connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        await ensurePermissions();
        connected = await PrintBluetoothThermal.connect(macPrinterAddress: mac!);
      }
      if (!connected) return false;
      return await PrintBluetoothThermal.writeBytes(bytes);
    } catch (_) {
      return false;
    }
  }
}
