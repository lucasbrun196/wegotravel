import 'package:flutter_test/flutter_test.dart';
import 'package:we_go_travel/data/models/bill.dart';
import 'package:we_go_travel/data/models/bill_entry.dart';
import 'package:we_go_travel/data/models/bill_settlement.dart';
import 'package:we_go_travel/data/models/bill_share.dart';
import 'package:we_go_travel/data/models/enums.dart';
import 'package:we_go_travel/features/expenses/controllers/money_controllers.dart';

void main() {
  Bill market(List<BillEntry> entries, BillStatus status, {List<String>? among}) => Bill(
        id: 'mercado',
        title: 'Mercado',
        categories: const [BillCategory.other],
        type: BillType.accumulating,
        paidByMemberId: 'lucas',
        participantIds: among ?? const ['lucas', 'arthur'],
        status: status,
        entriesTotalCents: entries.fold(0, (sum, e) => sum + e.amountCents),
        entriesCount: entries.length,
      );

  var n = 0;
  BillEntry buy(int cents, String payer) => BillEntry(
        id: 'e${n++}',
        billId: 'mercado',
        description: '',
        amountCents: cents,
        date: DateTime(2026, 12, 19),
        paidByMemberId: payer,
      );

  /// O que o fechamento grava: o acerto, com os pagamentos já feitos.
  List<BillShare> close(Bill bill, List<BillEntry> entries, [List<BillShare> old = const []]) {
    final byId = {for (final s in old) s.id: s};
    return [
      for (final s in BillSettlement.of(bill, entries, shares: old)
          .toShares(tripId: 't', billId: bill.id))
        byId[s.id] == null ? s : s.withPaymentOf(byId[s.id]!),
    ];
  }

  /// Marca as transferências como pagas, como o `payShares`.
  List<BillShare> pay(List<BillShare> shares) => [
        for (final s in shares)
          s.isOwnerShare
              ? s
              : s.copyWith(isPaid: true, paidAt: DateTime(2026, 12, 20), paidAmountCents: s.amountCents),
      ];

  BillShare share(List<BillShare> shares, String id) => shares.singleWhere((s) => s.id == id);

  final first = [buy(20000, 'lucas')];
  final paidShares = pay(close(market(first, BillStatus.settled), first));

  test('fechada e paga fica quitada; só fechada, não', () {
    final bill = market(first, BillStatus.settled);
    expect(BillSummary.from(bill, close(bill, first)).isSettled, isFalse);
    expect(BillSummary.from(bill, paidShares).isSettled, isTrue);
  });

  test('reaberta com gasto novo sai de quitada na hora', () {
    final entries = [...first, buy(5000, 'lucas')];
    final summary = BillSummary.from(market(entries, BillStatus.open), paidShares);
    expect(summary.isSettled, isFalse);
    expect(summary.totalCents, 25000);
    expect(summary.pendingCents, 5000);
  });

  test('reaberta sem gasto novo não está quitada, e volta a estar ao fechar', () {
    expect(BillSummary.from(market(first, BillStatus.open), paidShares).isSettled, isFalse);

    final bill = market(first, BillStatus.settled);
    expect(BillSummary.from(bill, close(bill, first, paidShares)).isSettled, isTrue);
  });

  test('fechada de novo, só a diferença fica em aberto', () {
    final entries = [...first, buy(5000, 'lucas')];
    final bill = market(entries, BillStatus.settled);
    final shares = close(bill, entries, paidShares);

    final debt = share(shares, '1_arthur_lucas');
    expect(debt.isPaid, isFalse);
    expect(debt.amountCents, 12500);
    expect(debt.effectivePaidCents, 10000);
    expect(debt.remainingCents, 2500);
    expect(debt.paidAt, isNotNull);

    final summary = BillSummary.from(bill, shares);
    expect(summary.isSettled, isFalse);
    expect(summary.pendingCents, 2500);

    // Paga a diferença, quitou.
    expect(BillSummary.from(bill, pay(shares)).isSettled, isTrue);
  });

  test('o gasto novo inverte a dívida sem perder o que já foi pago', () {
    // Arthur já passou 100 para Lucas e agora compra 100 para os dois:
    // Lucas deve 50 de volta. Só pelos lançamentos, Arthur ainda deveria.
    final entries = [...first, buy(10000, 'arthur')];
    final bill = market(entries, BillStatus.settled);
    final shares = close(bill, entries, paidShares);

    expect(share(shares, '1_arthur_lucas').isPaid, isTrue);
    expect(share(shares, '1_lucas_arthur').isPaid, isFalse);
    expect(share(shares, '1_lucas_arthur').amountCents, 5000);
    expect(BillSummary.from(bill, shares).pendingCents, 5000);
    expect(BillSummary.from(bill, pay(shares)).isSettled, isTrue);
  });

  test('gasto apagado depois de pago vira troco a devolver', () {
    final entries = [buy(12000, 'lucas')];
    final bill = market(entries, BillStatus.settled);
    final shares = close(bill, entries, paidShares);

    expect(share(shares, '1_lucas_arthur').remainingCents, 4000);
    final summary = BillSummary.from(bill, shares);
    expect(summary.totalCents, 12000);
    expect(summary.pendingCents, 4000);
  });

  test('quem pagou e saiu da conta recebe de volta', () {
    final bill = market(first, BillStatus.settled, among: ['lucas']);
    final shares = close(bill, first, paidShares);
    expect(share(shares, '1_lucas_arthur').remainingCents, 10000);
  });

  test('cota antiga, sem credor nem valor pago gravado, também conta', () {
    const old = BillShare(
      id: '1_arthur',
      billId: 'mercado',
      memberId: 'arthur',
      amountCents: 10000,
      isPaid: true,
    );
    final entries = [...first, buy(5000, 'lucas')];
    final settlement =
        BillSettlement.of(market(entries, BillStatus.settled), entries, shares: [old]);
    expect(settlement.transfers.single.fromId, 'arthur');
    expect(settlement.transfers.single.amountCents, 2500);
  });

  group('Conta de valor fixo editada depois de paga', () {
    Bill rent(int cents) => Bill(
          id: 'airbnb',
          title: 'Airbnb',
          categories: const [BillCategory.other],
          type: BillType.fixed,
          totalAmountCents: cents,
          paidByMemberId: 'lucas',
          participantIds: const ['lucas', 'arthur', 'ana'],
        );
    final paid = {for (final s in pay(rent(30000).generateShares(tripId: 't'))) s.id: s};
    List<BillShare> edited(int cents) => [
          for (final s in rent(cents).generateShares(tripId: 't')) s.withPaymentOf(paid[s.id]!),
        ];

    test('ficou mais cara: a diferença fica em aberto', () {
      final summary = BillSummary.from(rent(36000), edited(36000));
      expect(summary.isSettled, isFalse);
      expect(summary.pendingCents, 4000);
    });

    test('mesmo valor ou mais barata: segue quitada', () {
      expect(BillSummary.from(rent(30000), edited(30000)).isSettled, isTrue);
      expect(BillSummary.from(rent(24000), edited(24000)).isSettled, isTrue);
    });

    test('quem pagou a mais não quita a parte de outro', () {
      final shares = [
        for (final s in edited(24000))
          s.memberId == 'ana' ? s.copyWith(clearPayment: true) : s,
      ];
      expect(BillSummary.from(rent(24000), shares).pendingCents, 8000);
    });
  });
}
