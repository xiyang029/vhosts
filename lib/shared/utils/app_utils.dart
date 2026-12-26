bool isValidDnsServer(String value) {
  final input = value.trim();
  if (input.isEmpty || input.contains(RegExp(r'\s'))) {
    return false;
  }
  if (input.contains('://')) {
    if (!input.startsWith('dns://')) {
      return false;
    }
    final uri = Uri.tryParse(input);
    return uri != null && uri.host.isNotEmpty;
  }
  final uri = Uri.tryParse('dns://$input');
  return uri != null && uri.host.isNotEmpty;
}
