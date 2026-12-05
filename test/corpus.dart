// Real wallet SMS, anonymised, each with the result parse() must give.
// M2's parser_test.dart checks every case and prints the parse rate per provider.
//
// The repo is public. Before a message goes in, replace names, phone numbers,
// account numbers and transaction IDs with fakes of the same length and shape,
// and change nothing else: wording, spacing and line breaks stay exactly as
// sent. Raw dumps stay in private/.
//
// Aim for 20+ per provider, covering what you actually receive: sent, received,
// bill, top-up, ATM, fee, reversal, failed, plus OTPs and promos.

class Case {
  const Case(
    this.sender,
    this.body,
    this.kind, {
    this.amountMinor,
    this.counterparty,
    this.balanceMinor,
  });

  /// The exact SMS address, copied from the spike.
  final String sender;

  /// Pasted between r''' and ''' so quotes, $ and line breaks survive.
  final String body;

  /// 'debit' (fees too), 'credit' (reversals too), or 'ignore' (OTP, promo,
  /// failed payment: no money moved).
  final String kind;

  /// Paisa: Rs 1,250.50 is 125050.
  final int? amountMinor;
  final String? counterparty;

  /// The balance the message quotes, in paisa.
  final int? balanceMinor;
}

const corpus = <Case>[
  // Case('SENDER', r'''<anonymised message>''', 'debit',
  //     amountMinor: 50000, counterparty: 'Ahmed Khan', balanceMinor: 120000),
];
