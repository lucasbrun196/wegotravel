import '../../core/utils/money.dart';
import 'bill.dart';
import 'bill_entry.dart';
import 'bill_share.dart';
import 'enums.dart';

/// Uma transferência do acerto: [fromId] deve [amountCents] para [toId].
class SettlementTransfer {
  const SettlementTransfer({
    required this.fromId,
    required this.toId,
    required this.amountCents,
  });

  final String fromId;
  final String toId;
  final int amountCents;
}

/// O acerto de uma conta aberta em que cada lançamento pode ter sido
/// bancado por uma pessoa diferente — a gasolina que cada um pagou numa
/// parada — e dividido só entre algumas — a compra do mercado que só dois
/// comeram.
///
/// Cada pessoa tem o que **pagou** (soma dos lançamentos que bancou) e a
/// sua **parte** (cada lançamento dividido entre quem o divide). Quem pagou
/// mais que a parte recebe; quem pagou menos transfere. As transferências
/// saem do casamento guloso entre o maior devedor e o maior credor, o que
/// dá no máximo uma a menos que o número de pessoas.
///
/// Uma conta reaberta pode já ter transferências pagas. Elas entram no saldo
/// — quem já transferiu deve menos, quem já recebeu tem menos a receber —, e
/// [transfers] traz só o que **ainda falta** acertar. Sem isso, um gasto novo
/// que invertesse a dívida sumiria com o que já tinha sido pago.
///
/// Função pura e em centavos inteiros: a soma das partes bate com o total,
/// e o que cada um transfere bate com o quanto ficou devendo.
class BillSettlement {
  const BillSettlement._({
    required this.totalCents,
    required this.paidCents,
    required this.owedCents,
    required this.transfers,
    required this.payments,
    required this.memberIds,
  });

  /// [shares] são as cotas que a conta já tem, de um fechamento anterior: é
  /// delas que saem as transferências já pagas.
  factory BillSettlement.of(
    Bill bill,
    List<BillEntry> entries, {
    List<BillShare> shares = const [],
  }) {
    final payments = _paymentsIn(bill, shares);
    final paid = <String, int>{};
    var total = 0;

    // Os lançamentos se agrupam por quem os divide, e cada grupo é somado
    // antes de dividir: a divisão de cada lançamento em separado jogaria o
    // centavo de resto sempre na mesma pessoa. Com todos divididos por
    // todos, sobra um grupo só — a conta inteira dividida uma vez.
    final groups = <String, (List<String>, int)>{};
    for (final entry in entries) {
      total += entry.amountCents;
      // Lançamento antigo, de antes de cada um ter pagador, fica com quem
      // bancou a conta. Sem nenhum dos dois, entra no total e na parte de
      // cada um, mas não gera transferência para ninguém.
      final payer = entry.paidByMemberId ?? bill.paidByMemberId;
      if (payer != null) paid[payer] = (paid[payer] ?? 0) + entry.amountCents;

      final among = entry.splitAmong(bill);
      final key = among.join('|');
      final (_, sum) = groups[key] ?? (among, 0);
      groups[key] = (among, sum + entry.amountCents);
    }

    final custom = bill.splitMode == SplitMode.custom && bill.customWeights.isNotEmpty;
    final owed = <String, int>{};
    for (final (among, sum) in groups.values) {
      if (among.isEmpty) continue;
      final parts = custom
          ? Money.divideByWeights(sum, among.map((m) => bill.customWeights[m] ?? 1).toList())
          : Money.divide(sum, among.length);
      for (var i = 0; i < among.length; i++) {
        owed[among[i]] = (owed[among[i]] ?? 0) + parts[i];
      }
    }

    final participants = bill.participantIds.isEmpty
        ? [?bill.paidByMemberId]
        : bill.participantIds;

    // Participantes primeiro, na ordem da conta; depois quem só aparece
    // num lançamento ou só pagou algo sem entrar na divisão.
    // Quem já transferiu ou recebeu também entra, mesmo fora de tudo agora:
    // o dinheiro dele precisa voltar.
    final memberIds = {
      ...participants,
      ...owed.keys,
      ...paid.keys,
      for (final p in payments) ...[p.fromId, p.toId],
    }.toList();
    // Quem divide a conta mas ficou de fora de todos os lançamentos não
    // deve nada — e ainda aparece no acerto, com zero.
    for (final id in participants) {
      owed.putIfAbsent(id, () => 0);
    }

    return BillSettlement._(
      totalCents: total,
      paidCents: paid,
      owedCents: owed,
      transfers: _match(memberIds, paid, owed, payments),
      payments: payments,
      memberIds: memberIds,
    );
  }

  final int totalCents;
  final Map<String, int> paidCents;
  final Map<String, int> owedCents;

  /// O que ainda falta transferir.
  final List<SettlementTransfer> transfers;

  /// O que já foi transferido num fechamento anterior.
  final List<SettlementTransfer> payments;

  /// Todo mundo que aparece no acerto: quem divide e quem pagou.
  final List<String> memberIds;

  int paidBy(String memberId) => paidCents[memberId] ?? 0;
  int owedBy(String memberId) => owedCents[memberId] ?? 0;

  /// Só pelos lançamentos, antes de qualquer transferência.
  /// Positivo: tem a receber. Negativo: tem a pagar.
  int balanceOf(String memberId) => paidBy(memberId) - owedBy(memberId);

  List<SettlementTransfer> debtsOf(String memberId) =>
      transfers.where((t) => t.fromId == memberId).toList();

  List<SettlementTransfer> creditsOf(String memberId) =>
      transfers.where((t) => t.toId == memberId).toList();

  static List<SettlementTransfer> _paymentsIn(Bill bill, List<BillShare> shares) => [
        for (final s in shares)
          if (!s.isOwnerShare && s.effectivePaidCents > 0)
            // Cota antiga não diz o credor: quem recebia era quem bancou.
            if (s.creditorId ?? bill.paidByMemberId case final to? when to != s.memberId)
              SettlementTransfer(
                fromId: s.memberId,
                toId: to,
                amountCents: s.effectivePaidCents,
              ),
      ];

  static List<SettlementTransfer> _match(
    List<String> memberIds,
    Map<String, int> paid,
    Map<String, int> owed,
    List<SettlementTransfer> payments,
  ) {
    final settled = <String, int>{};
    for (final p in payments) {
      settled[p.fromId] = (settled[p.fromId] ?? 0) + p.amountCents;
      settled[p.toId] = (settled[p.toId] ?? 0) - p.amountCents;
    }

    final creditors = <MapEntry<String, int>>[];
    final debtors = <MapEntry<String, int>>[];
    for (final id in memberIds) {
      final balance = (paid[id] ?? 0) - (owed[id] ?? 0) + (settled[id] ?? 0);
      if (balance > 0) creditors.add(MapEntry(id, balance));
      if (balance < 0) debtors.add(MapEntry(id, -balance));
    }

    // Maior valor primeiro; empate pela ordem da conta, para o mesmo
    // acerto sair sempre igual.
    int byAmount(MapEntry<String, int> a, MapEntry<String, int> b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : memberIds.indexOf(a.key).compareTo(memberIds.indexOf(b.key));
    }

    creditors.sort(byAmount);
    debtors.sort(byAmount);

    final transfers = <SettlementTransfer>[];
    var c = 0, d = 0;
    var credit = creditors.isEmpty ? 0 : creditors.first.value;
    var debt = debtors.isEmpty ? 0 : debtors.first.value;

    while (c < creditors.length && d < debtors.length) {
      final amount = credit < debt ? credit : debt;
      transfers.add(SettlementTransfer(
        fromId: debtors[d].key,
        toId: creditors[c].key,
        amountCents: amount,
      ));
      credit -= amount;
      debt -= amount;
      if (credit == 0 && ++c < creditors.length) credit = creditors[c].value;
      if (debt == 0 && ++d < debtors.length) debt = debtors[d].value;
    }

    return transfers;
  }

  /// As cotas que o fechamento grava.
  ///
  /// Uma por transferência (`1_{devedor}_{credor}`, com [BillShare.creditorId])
  /// e uma "própria" por pessoa (`1_{uid}`, [BillShare.isOwnerShare]) com a
  /// parte que ela cobriu do próprio bolso — que não gera transferência,
  /// mas mantém a soma das cotas igual ao total da conta.
  ///
  /// A cota de uma transferência soma o que já foi pago ao que falta; quem
  /// diz quanto dela está pago é o [BillShare.withPaymentOf]. A soma só passa
  /// do total quando alguém pagou mais do que devia e tem troco a receber.
  List<BillShare> toShares({required String tripId, required String billId}) {
    final shares = <BillShare>[];

    final gross = <(String, String), int>{};
    for (final t in [...payments, ...transfers]) {
      gross.update((t.fromId, t.toId), (v) => v + t.amountCents, ifAbsent: () => t.amountCents);
    }

    for (final id in memberIds) {
      final outgoing = gross.entries
          .where((e) => e.key.$1 == id)
          .fold<int>(0, (sum, e) => sum + e.value);
      final own = owedBy(id) - outgoing;
      if (own > 0) {
        shares.add(BillShare(
          id: '1_$id',
          billId: billId,
          tripId: tripId,
          memberId: id,
          amountCents: own,
          isOwnerShare: true,
        ));
      }
    }

    for (final MapEntry(key: (from, to), value: cents) in gross.entries) {
      shares.add(BillShare(
        id: '1_${from}_$to',
        billId: billId,
        tripId: tripId,
        memberId: from,
        creditorId: to,
        amountCents: cents,
      ));
    }

    return shares;
  }
}
