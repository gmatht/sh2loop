// QtTest smoke test for the Fil-C port.
// Build and run: harness/filc/smoke.sh test
#include <QtTest>

class SmokeTest : public QObject
{
    Q_OBJECT
private slots:
    void arithmetic() { QCOMPARE(1 + 1, 2); }
    void strings() { QVERIFY(QStringLiteral("ab").contains(QLatin1Char('b'))); }
};

QTEST_GUILESS_MAIN(SmokeTest)
#include "qttest-smoke.moc"
