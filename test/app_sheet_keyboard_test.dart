import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:we_go_travel/core/theme/app_theme.dart';
import 'package:we_go_travel/shared/widgets/layout/app_sheet.dart';
import 'package:we_go_travel/shared/widgets/layout/app_shell.dart';

void main() {
  // Dentro da viagem o Scaffold da casca já encolhe o corpo quando o
  // teclado sobe. O sheet descontava o teclado outra vez e ficava vazio.
  testWidgets('formulário continua visível com o teclado aberto', (tester) async {
    tester.view.physicalSize = const Size(360, 684);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: AppShell(
            currentIndex: 0,
            onDestinationSelected: (_) {},
            // O Navigator da casca, como o do ShellRoute.
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute(
                builder: (context) => TextButton(
                  onPressed: () => showAppSheet<void>(
                    context: context,
                    title: 'Editar lançamento',
                    subtitle: 'Mercado',
                    builder: (_) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                TextField(autofocus: true),
                                SizedBox(height: 600),
                              ],
                            ),
                          ),
                        ),
                        SheetActions(
                          primaryLabel: 'Salvar',
                          onPrimary: () {},
                          secondaryLabel: 'Cancelar',
                          onSecondary: () {},
                        ),
                      ],
                    ),
                  ),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    // Teclado de 300 mais a barra do Chrome, que o motor soma ao recuo.
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final area = tester.getRect(find.byType(SingleChildScrollView));
    final field = tester.getRect(find.byType(TextField));
    expect(field.top, greaterThanOrEqualTo(area.top));
    expect(field.bottom, lessThanOrEqualTo(area.bottom));
    expect(tester.getRect(find.text('Salvar')).bottom, lessThanOrEqualTo(684 - 340));

    // Sem o teclado, o rodapé volta inteiro.
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('Cancelar'), findsOneWidget);
  });
}
