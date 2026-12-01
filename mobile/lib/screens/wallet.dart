import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../api.dart';
import '../ui.dart';

class WalletPage extends StatefulWidget {
  const WalletPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<WalletPage> createState() => _WalletState();
}

class _WalletState extends State<WalletPage> {
  Json capabilities = {};
  final list = GlobalKey<PageListState>();
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = obj(await widget.api.request('wallets/capabilities/'));
      await widget.api.allCountries();
      if (mounted) setState(() => capabilities = d);
    } catch (e) {
      if (mounted) notice(context, e);
    }
  }

  Future<void> send(Json wallet) async {
    final key = const Uuid().v4();
    Json? first;
    final ok = await edit(context,
        title: 'Send from wallet',
        action: 'Confirm transfer',
        description:
            'Available: ${widget.api.currency(wallet['currency'])} ${wallet['balance']}. Confirm the recipient wallet ID directly with the recipient. Transfers may not be reversible.',
        fields: [
          const Field('recipient', 'Recipient wallet ID', max: 36),
          Field('amount', 'Amount (${widget.api.currency(wallet['currency'])})',
              type: const TextInputType.numberWithOptions(decimal: true),
              validate: (v) => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v) &&
                      (double.tryParse(v) ?? 0) > 0
                  ? null
                  : 'Enter a positive amount with up to two decimals')
        ], save: (d) async {
      first ??= Map.from(d);
      if (first!['recipient'] != d['recipient'] ||
          first!['amount'] != d['amount'])
        throw ApiException(
            'Check history before changing a transfer that may already have been submitted.');
      await widget.api.request('wallets/send/',
          method: 'POST',
          data: {...d, 'sender': wallet['id'], 'idempotency_key': key});
    });
    if (ok) list.currentState?.reload();
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Wallet',
      actions: [
        IconButton(
            tooltip: 'Transfer history',
            onPressed: () => go(
                c,
                Frame(
                    title: 'Transfer history',
                    child: PageList(
                        api: widget.api,
                        path: 'wallets/history/',
                        tile: (t, _) => Card(
                            child: ListTile(
                                leading: Icon(t['direction'] == 'sent'
                                    ? Icons.north_east
                                    : Icons.south_west),
                                title: Text(
                                    '${widget.api.currency(t['currency_id'])} ${t['amount']}'),
                                subtitle: Text(
                                    '${t['direction']} · ${dateLabel(t['created_at'])}')))))),
            icon: const Icon(Icons.history))
      ],
      child: PageList(
          key: list,
          api: widget.api,
          path: 'wallets/',
          header:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Card(
              color: Theme.of(c).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(EchoSpace.lg),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Wallet overview',
                          style: Theme.of(c).textTheme.titleLarge?.copyWith(
                                color: Theme.of(c)
                                    .colorScheme
                                    .onSecondaryContainer,
                              )),
                      const SizedBox(height: EchoSpace.sm),
                      Text(capabilities['transfers_enabled'] == true
                          ? 'Transfers require verified, unfrozen wallets in enabled markets.'
                          : 'Wallet transfers are currently unavailable.'),
                    ]),
              ),
            ),
            const Note(
                'Deposits, withdrawals and gift sending are not available yet.'),
            TextButton(
                onPressed: () => go(
                    c,
                    Frame(
                        title: 'Gift catalogue',
                        child: PageList(
                            api: widget.api,
                            path: 'gifts/',
                            header: const Note(
                                'Gifts cannot be sent yet. Creator allocation and settlement must be completed first.'),
                            tile: (g, _) => Card(
                                child: ListTile(
                                    leading: Icon(Icons.card_giftcard,
                                        color:
                                            Theme.of(c).colorScheme.secondary),
                                    title: Text('${g['name']}'),
                                    subtitle: Text(
                                        '${widget.api.currency(g['currency'])} ${g['price']}')))))),
                child: const Text('Browse gift catalogue'))
          ]),
          empty: 'No wallet yet',
          hint: 'Wallets must be provisioned and verified before use.',
          tile: (w, _) => Card(
              child: Padding(
                  padding: const EdgeInsets.all(EchoSpace.lg),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.api.currency(w['currency']),
                            style: Theme.of(c).textTheme.titleMedium),
                        Text('${w['balance']}',
                            style:
                                Theme.of(c).textTheme.headlineLarge?.copyWith(
                                      color: Theme.of(c).colorScheme.primary,
                                    )),
                        Chip(
                            label: Text(w['is_frozen'] == true
                                ? 'Frozen'
                                : w['is_verified'] == true
                                    ? 'Verified'
                                    : 'Awaiting verification')),
                        const SizedBox(height: 12),
                        SelectableText('Wallet ID: ${w['id']}',
                            style: const TextStyle(fontSize: 11)),
                        if (capabilities['transfers_enabled'] == true &&
                            w['is_verified'] == true &&
                            w['is_frozen'] != true)
                          FilledButton(
                              onPressed: () => send(w),
                              child: const Text('Send money'))
                      ])))));
}
