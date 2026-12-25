/// Formats an amount as rupees with Indian grouping, e.g. ₹12,34,567.00
String formatRupees(num amount) {
  final parts = amount.abs().toStringAsFixed(2).split('.');
  final whole = parts[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d\d)+\d$)'),
    (match) => '${match[1]},',
  );
  return '${amount < 0 ? '-' : ''}₹$whole.${parts[1]}';
}

/// Returns an error message, or null if the amount can be saved.
String? validateAmount(String? value) {
  final text = (value ?? '').trim();
  if (!RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(text) ||
      double.parse(text) <= 0) {
    return 'Enter an amount above 0, with up to 2 decimals';
  }
  return null;
}
