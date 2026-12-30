// QtWidgets smoke test for Fil-C, using the minimal static QPA plugin.
#include <QApplication>
#include <QLabel>
#include <QMainWindow>
#include <QString>
#include <QTextEdit>
#include <QTimer>
#include <QtPlugin>

#include <cstdio>
#include <cstring>

Q_IMPORT_PLUGIN(QMinimalIntegrationPlugin)

static bool expect(bool condition, const char *what)
{
    if (!condition)
        std::fprintf(stderr, "FAIL: %s\n", what);
    return condition;
}

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    bool ok = true;

    const QByteArray platform = QApplication::platformName().toLatin1();
    ok &= expect(std::strcmp(platform.constData(), "minimal") == 0,
                 "QPA platform is not minimal");

    QMainWindow window;
    window.setWindowTitle(QStringLiteral("widgets smoke"));
    window.resize(320, 240);

    QLabel *label = new QLabel(QStringLiteral("hello widgets"));
    window.setCentralWidget(label);

    QTextEdit *editor = new QTextEdit(&window);
    editor->setPlainText(QStringLiteral("QTextEdit works"));
    window.statusBar(); // not used; keeps a widget dependency light

    ok &= expect(window.centralWidget() == label, "central widget is not the label");
    ok &= expect(editor->toPlainText() == QStringLiteral("QTextEdit works"),
                 "QTextEdit text mismatch");

    window.show();
    ok &= expect(window.isVisible(), "QMainWindow is not visible");

    bool timerRan = false;
    QTimer::singleShot(0, &window, [&]() {
        timerRan = true;
        ok &= expect(window.isVisible(), "QMainWindow is not visible in timer");
        ok &= expect(label->text() == QStringLiteral("hello widgets"),
                     "QLabel text mismatch");
        std::printf("widgets %s: platform=%s label=%s\n",
                    ok ? "ok" : "failed", platform.constData(),
                    label->text().toLatin1().constData());
        app.quit();
    });

    const int rc = app.exec();
    ok &= expect(timerRan, "QTimer::singleShot did not fire");
    window.close();

    if (!ok || rc != 0)
        return 1;
    return 0;
}
