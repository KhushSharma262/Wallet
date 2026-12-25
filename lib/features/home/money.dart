/// Formats an amount as rupees with Indian grouping, e.g. ₹12,34,567.00
String formatRupees(num amount) {
  final parts = amount.abs().toStringAsFixed(2).split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d\d)+\d$)'),
    (match) => '${match[1]},',
  );
  return '${amount < 0 ? '-' : ''}₹$whole.${parts[1]}';
}
