import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/category_item.dart';
import '../models/transaction_item.dart';

class ExportHelper {
  static String generateCsv(List<TransactionItem> transactions) {
    final buffer = StringBuffer();
    // CSV Header
    buffer.writeln('ID Transaksi,Tanggal,Waktu,Tipe,Kategori,Judul,Nominal,Sumber Dana,Catatan,Status');

    for (var tx in transactions) {
      final typeStr = tx.type == TransactionType.income ? 'Pemasukan' : 'Pengeluaran';
      final dateStr = '${tx.date.year}-${tx.date.month.toString().padLeft(2, '0')}-${tx.date.day.toString().padLeft(2, '0')}';
      final timeStr = '${tx.date.hour.toString().padLeft(2, '0')}:${tx.date.minute.toString().padLeft(2, '0')}';
      final titleEscaped = '"${tx.title.replaceAll('"', '""')}"';
      final noteEscaped = '"${tx.note.replaceAll('"', '""')}"';

      buffer.writeln('${tx.id},$dateStr,$timeStr,$typeStr,"${tx.categoryName}",$titleEscaped,${tx.amount.toInt()},"${tx.walletName}",$noteEscaped,Offline SQLite');
    }

    return buffer.toString();
  }

  static Future<String?> exportAndShareCsv(List<TransactionItem> transactions) async {
    try {
      final csvData = generateCsv(transactions);
      final fileName = 'LastMile_Laporan_${DateTime.now().millisecondsSinceEpoch}.csv';

      if (kIsWeb) {
        return 'CSV berhasil digenerate!';
      }

      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsString(csvData);

      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'text/csv')],
        text: 'Laporan Last Mile (100% Offline SQLite)',
        subject: 'Laporan Last Mile',
      );

      return file.path;
    } catch (e) {
      debugPrint('Export error: $e');
      return null;
    }
  }
}
