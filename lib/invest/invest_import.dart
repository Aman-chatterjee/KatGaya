import 'package:uuid/uuid.dart';

import '../data/models.dart';
import '../data/repository.dart';
import 'broker.dart';
import 'epf.dart';
import 'investment.dart';

/// "Acme Software" from "ACME SOFTWARE PRIVATE LIMITED".
String shortCompany(String name) {
  final words = name
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty && !const {'LIMITED', 'LTD', 'LTD.', 'PVT', 'PVT.', 'PRIVATE', 'P'}.contains(w.toUpperCase()))
      .map((w) => w.length <= 3 && w == w.toUpperCase() ? w : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
      .toList();
  return words.join(' ');
}

/// Saves [book] into your EPF: the one with its member ID, else an EPF you
/// added without a passbook, else a new one. The same year again replaces
/// it. Returns the account.
Account importEpfPassbook(Repository repo, EpfPassbook book, {DateTime? now}) {
  final invs = repo.investments();
  Account? target;
  for (final id in repo.accountsWithStatements('epf')) {
    final books = repo.statements(id, 'epf');
    if (books.isNotEmpty && EpfPassbook.fromJson(books.last).memberId == book.memberId) {
      target = repo.account(id);
      break;
    }
  }
  target ??= repo
      .accounts(deposits: true)
      .where((a) => invs[a.id]?.type == InvestType.epf && repo.statements(a.id, 'epf').isEmpty)
      .firstOrNull;
  if (target == null) {
    final company = shortCompany(book.establishment);
    target = Account(
      id: const Uuid().v4(),
      kind: AccountKind.bank,
      name: company.isEmpty ? 'EPF' : 'EPF ($company)',
      institution: 'EPFO',
      createdAt: now ?? DateTime.now(),
    );
    repo.batch(() {
      repo.saveAccount(target!);
      repo.saveInvestment(Investment(
          accountId: target.id, type: InvestType.epf, rate: InvestType.epf.defaultRate, start: book.start));
    });
  }
  repo.saveStatement(target.id, 'epf', book.year, book.toJson());
  return repo.account(target.id)!;
}

/// Saves [h] as your holdings with that broker (replacing the last report).
/// Returns the account.
Account importBrokerHoldings(Repository repo, BrokerHoldings h, {DateTime? now}) {
  final invs = repo.investments();
  final type = h.funds ? InvestType.mutualFund : InvestType.stocks;
  Account? target;
  for (final id in repo.accountsWithStatements('holdings')) {
    final last = repo.statements(id, 'holdings').last;
    final was = BrokerHoldings.fromJson(last);
    if (was.broker == h.broker && was.funds == h.funds) {
      target = repo.account(id);
      break;
    }
  }
  target ??= repo
      .accounts(deposits: true)
      .where((a) =>
          invs[a.id]?.type == type &&
          '${a.name} ${a.institution}'.toLowerCase().contains(h.broker.toLowerCase()))
      .firstOrNull;
  if (target == null) {
    target = Account(
      id: const Uuid().v4(),
      kind: AccountKind.bank,
      name: '${h.broker} ${h.funds ? 'mutual funds' : 'stocks'}',
      institution: h.broker,
      createdAt: now ?? DateTime.now(),
    );
    repo.saveAccount(target);
  }
  final inv = invs[target.id];
  repo.batch(() {
    repo.saveInvestment(Investment(
      accountId: target!.id,
      type: type,
      rate: inv?.rate,
      start: inv?.start,
      value: h.value,
      valueAt: h.asOf,
    ));
    repo.saveStatement(target.id, 'holdings', 0, h.toJson());
  });
  return repo.account(target.id)!;
}
