import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

// ================= Helpers =================

double toD(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0;
}

int toI(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? 0;
}

String toS(dynamic v) => v == null ? '' : v.toString();

Map<String, dynamic> toMap(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

List<dynamic> toList(dynamic v) => v is List ? v : <dynamic>[];

String n2(num v) => v.toStringAsFixed(2);

DateTime? parseDate(String s) => DateTime.tryParse(s.replaceFirst(' ', 'T'));

String fmtTime(String s) {
  final d = parseDate(s);
  if (d == null) return s;
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final ap = d.hour < 12 ? 'AM' : 'PM';
  return '$h:${d.minute.toString().padLeft(2, '0')} $ap';
}

// For receipts: 04/12/2026 09:35
String fmtReceiptDate(String s) {
  final d = parseDate(s);
  if (d == null) return s;
  String p(int v) => v.toString().padLeft(2, '0');
  return '${p(d.day)}/${p(d.month)}/${d.year} ${p(d.hour)}:${p(d.minute)}';
}

final navigatorKey = GlobalKey<NavigatorState>();

void showMsg(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg)));
}

Color statusColor(String s) {
  switch (s) {
    case 'pending':
      return Colors.red;
    case 'confirmed':
      return Colors.orange;
    case 'assigned':
      return Colors.indigo;
    case 'picked':
      return Colors.purple;
    case 'on_the_way':
      return Colors.blue;
    case 'delivered':
      return Colors.green;
    case 'cancelled':
      return Colors.grey;
  }
  return Colors.grey;
}

// ================= API =================

class ApiException implements Exception {
  final String message;
  ApiException(this.message);
  @override
  String toString() => message;
}

class Api {
  static const String baseUrl = 'https://grocery.droplomart.com/api';

  static String? token;
  static void Function()? onUnauthorized;

  static Future<void> loadToken() async {
    final p = await SharedPreferences.getInstance();
    token = p.getString('shop_token');
  }

  static Future<void> saveToken(String? t) async {
    token = t;
    final p = await SharedPreferences.getInstance();
    if (t == null) {
      await p.remove('shop_token');
    } else {
      await p.setString('shop_token', t);
    }
  }

  static Map<String, String> _headers() => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  /// GET shop.php?action=...
  static Future<dynamic> get(String action,
      [Map<String, dynamic> query = const {}]) {
    final params = <String, String>{'action': action};
    query.forEach((k, v) {
      if (v != null) params[k] = v.toString();
    });
    if (token != null) params['token'] = token!;
    final uri = Uri.parse('$baseUrl/shop.php').replace(queryParameters: params);
    return _send(() => http.get(uri, headers: _headers()));
  }

  /// POST shop.php?action=...
  static Future<dynamic> post(String action,
      [Map<String, dynamic> body = const {}]) {
    final uri = Uri.parse('$baseUrl/shop.php')
        .replace(queryParameters: {'action': action});
    final data = <String, dynamic>{...body};
    if (token != null) data['token'] = token;
    return _send(
        () => http.post(uri, headers: _headers(), body: jsonEncode(data)));
  }

  static Future<dynamic> _send(Future<http.Response> Function() fn) async {
    http.Response res;
    try {
      res = await fn().timeout(const Duration(seconds: 20));
    } on SocketException {
      throw ApiException('No internet connection');
    } on TimeoutException {
      throw ApiException('Server is taking too long');
    } on http.ClientException {
      throw ApiException('No internet connection');
    }

    Map<String, dynamic> j;
    try {
      j = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
    } catch (_) {
      throw ApiException('Server error (${res.statusCode})');
    }

    if (res.statusCode == 401 && token != null) {
      await saveToken(null);
      onUnauthorized?.call();
    }
    if (j['status'] == true) return j['data'];
    throw ApiException((j['message'] ?? 'Something went wrong').toString());
  }
}
