class Remittance {
  final int? id;
  final String date; // ISO 8601
  final double amount; // amount in foreign currency
  final String
      currency; // e.g. USD, SAR, AED, SGD, HKD, JPY, GBP, EUR, KRW, QAR
  final String recipientName;
  final String platform; // e.g. Western Union, GCash Padala, Remitly
  final double fee;
  final String notes;

  // PHP equivalent stored at save time (computed from live cached rate).
  // Stored separately so it reflects the rate on the day of remittance.
  final double amountPHP;

  const Remittance({
    this.id,
    required this.date,
    required this.amount,
    required this.currency,
    required this.recipientName,
    required this.platform,
    this.fee = 0.0,
    this.notes = '',
    this.amountPHP = 0.0,
  });

  factory Remittance.fromMap(Map<String, dynamic> m) => Remittance(
        id: m['id'] as int?,
        date: m['date'] as String,
        amount: (m['amount'] as num).toDouble(),
        currency: m['currency'] as String,
        recipientName: m['recipient_name'] as String,
        platform: m['platform'] as String,
        fee: (m['fee'] as num? ?? 0).toDouble(),
        notes: m['notes'] as String? ?? '',
        amountPHP: (m['amount_php'] as num? ?? 0).toDouble(),
      );

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'date': date,
        'amount': amount,
        'currency': currency,
        'recipient_name': recipientName,
        'platform': platform,
        'fee': fee,
        'notes': notes,
        'amount_php': amountPHP,
      };
}
