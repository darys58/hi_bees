import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_localizations.dart';
import '../globals.dart' as globals;
import '../models/memory.dart';
import '../helpers/subskrypcja.dart';
import '../screens/voice_subscription_screen.dart';
import '../screens/voice_vosk_screen.dart';

//Komunikat o końcu bezpłatnego okresu sterowania głosem (22.11.2026, plan_subskrypcja_glos.md pkt 21).
//Termin = memory.ddo konkretnego konta (31.12.2026 dla wszystkich dotychczasowych, miesiąc od
//aktywacji dla nowych kont od 2027), więc nic tu nie jest wpisane na sztywno.
//Widzi go tylko ten, kto ma przycisk głosu (konto aktywowane, nie "bez_klucza", język PL/EN)
//i jest w okresie bezpłatnym (Subskrypcja.okresBezplatny - nie ma i nie miał subskrypcji).
//1. PasekOkresuBezplatnego - wąski pasek nad przyciskiem "Sterowanie głosem" przez ostatnie
//   30 dni, w ostatnich 7 pomarańczowy; dotknięcie = ekran subskrypcji.
//2. otworzSterowanieGlosem() - przycisk głosu: w ostatnich 7 dniach JEDEN raz okno z informacją
//   (zapamiętane w SharedPreferences razem z datą ddo - nowa data = okno pokaże się znów).
//   W aplikacji NIE ma linku do zakupu na stronie (zasady Apple i Google o płatnościach poza sklepem).

const int _dniPaska = 30;
const int _dniOkna = 7;
const String _kluczOkna = 'glosKoniecOkresuOkno'; //wartość = ddo, dla którego okno już było

String _ddo(BuildContext context, {bool listen = false}) {
  final m = Provider.of<Memory>(context, listen: listen).items;
  return m.isNotEmpty ? m[0].ddo : '';
}

bool _przyciskGlosu() =>
    globals.key != '' &&
    globals.key != 'bez_klucza' &&
    (globals.jezyk == 'pl_PL' || globals.jezyk == 'en_US');

//dni do końca okresu bezpłatnego, gdy komunikat ma sens; null = nie pokazywać
int? _dniOkresu(String ddo) {
  if (!_przyciskGlosu() || !Subskrypcja.okresBezplatny) return null;
  final int? dni = Subskrypcja.dniDoKonca(ddo);
  if (dni == null || dni < 0 || dni > _dniPaska) return null;
  return dni;
}

class PasekOkresuBezplatnego extends StatelessWidget {
  const PasekOkresuBezplatnego({super.key});

  @override
  Widget build(BuildContext context) {
    final String ddo = _ddo(context, listen: true);
    //SDK zgłasza stan konta po starcie i po zakupie - pasek pojawia się / znika bez restartu
    return ValueListenableBuilder<int>(
      valueListenable: Subskrypcja.zmiana,
      builder: (context, _, __) {
        final int? dni = _dniOkresu(ddo);
        if (dni == null) return const SizedBox.shrink();
        final l = AppLocalizations.of(context)!;
        final bool pilne = dni <= _dniOkna;
        final String data = Subskrypcja.naEkran(ddo, l.subLifetime);
        return Material(
          color: pilne ? Colors.orange[200] : const Color(0xFFFFF8E1),
          child: InkWell(
            onTap: () => Navigator.of(context).pushNamed(VoiceSubscriptionScreen.routeName),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.mic_none, size: 16, color: Colors.black87),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${l.voiceFreeUntil(data)} (${l.voiceDaysLeft(dni)})',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Colors.black87),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

//Przycisk "Sterowanie głosem" na ekranie startowym (oba drzewa). Po terminie bez subskrypcji -
//ekran zakupu (jak od 08.10.2026); w ostatnich 7 dniach okresu bezpłatnego - raz okno z informacją.
//Future kończy się po POWROCIE z otwartego ekranu - fork heymaya wznawia wtedy swoją sesję NFC.
Future<void> otworzSterowanieGlosem(BuildContext context) async {
  final String ddo = _ddo(context);
  if (!Subskrypcja.glosDostepny(ddo)) {
    await Navigator.of(context).pushNamed(VoiceSubscriptionScreen.routeName, arguments: {'zGlosu': true});
    return;
  }
  final int? dni = _dniOkresu(ddo);
  if (dni != null && dni <= _dniOkna) {
    bool pokaz = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_kluczOkna) != ddo) {
        await prefs.setString(_kluczOkna, ddo);
        pokaz = true;
      }
    } catch (_) {}
    if (!context.mounted) return;
    if (pokaz) {
      final bool? doSubskrypcji = await _oknoKoncaOkresu(context, ddo);
      if (!context.mounted) return;
      if (doSubskrypcji == true) {
        //po zakupie ekran subskrypcji sam przechodzi do sterowania głosem
        await Navigator.of(context).pushNamed(VoiceSubscriptionScreen.routeName, arguments: {'zGlosu': true});
        return;
      }
    }
  }
  await Navigator.of(context).pushNamed(VoiceVoskScreen.routeName);
}

Future<bool?> _oknoKoncaOkresu(BuildContext context, String ddo) {
  final l = AppLocalizations.of(context)!;
  final String data = Subskrypcja.naEkran(ddo, l.subLifetime);
  //cena w walucie sklepu; bez internetu / bez odpowiedzi sklepu okno jest bez ceny
  final Future<String?> cena = Subskrypcja.pakiet()
      .then<String?>((p) => p?.storeProduct.priceString)
      .timeout(const Duration(seconds: 4), onTimeout: () => null)
      .catchError((_) => null);
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(l.voiceFreeEndingTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l.voiceFreeEndingBody(data), style: const TextStyle(fontSize: 15)),
            FutureBuilder<String?>(
              future: cena,
              builder: (ctx, s) => (s.data == null || s.data!.isEmpty)
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(l.subPricePerYear(s.data!),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l.lAter)),
        TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(l.subTitle)),
      ],
    ),
  );
}
