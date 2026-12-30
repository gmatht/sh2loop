// QRegularExpression smoke test for the Fil-C port without JIT.
#include <QCoreApplication>
#include <QRegularExpression>
#include <QRegularExpressionMatch>
#include <QRegularExpressionMatchIterator>
#include <QString>
#include <QStringList>
#include <cstdio>

static int fail(const char *message)
{
    std::fprintf(stderr, "qregex nojit smoke failed: %s\n", message);
    return 1;
}

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);
    qputenv("QT_ENABLE_REGEXP_JIT", "0");

    const QRegularExpression pair(QStringLiteral("^(\\w+)-(\\d+)$"));
    if (!pair.isValid())
        return fail("pair pattern is invalid");
    const QRegularExpressionMatch match = pair.match(QStringLiteral("item-42"));
    if (!match.hasMatch() || match.captured(1) != QStringLiteral("item")
        || match.captured(2).toInt() != 42)
        return fail("pair match is wrong");

    const QRegularExpression words(QStringLiteral("([a-z]+)(\\d*)"));
    QStringList matches;
    QRegularExpressionMatchIterator iter = words.globalMatch(QStringLiteral("abc1 xyz"));
    while (iter.hasNext())
        matches << iter.next().captured(0);
    if (matches != QStringList({QStringLiteral("abc1"), QStringLiteral("xyz")}))
        return fail("global match is wrong");

    const QRegularExpression lookahead(QStringLiteral("foo(?=bar)"));
    if (!lookahead.match(QStringLiteral("foobar")).hasMatch()
        || lookahead.match(QStringLiteral("foobaz")).hasMatch())
        return fail("lookahead match is wrong");

    const QRegularExpression backref(QStringLiteral("(\\w)\\1"));
    if (!backref.match(QStringLiteral("aa")).hasMatch()
        || backref.match(QStringLiteral("ab")).hasMatch())
        return fail("backreference match is wrong");

    const QRegularExpression invalid(QStringLiteral("("));
    if (invalid.isValid() || invalid.errorString().isEmpty())
        return fail("invalid pattern was accepted");

    QString replaced = QStringLiteral("a1b2c3");
    replaced.replace(QRegularExpression(QStringLiteral("\\d")),
                     QStringLiteral("#"));
    if (replaced != QStringLiteral("a#b#c#"))
        return fail("replacement is wrong");

    const QByteArray replacedUtf8 = replaced.toUtf8();
    std::printf("qregex nojit smoke passed: env=%s matches=%lld replaced=%s\n",
                qgetenv("QT_ENABLE_REGEXP_JIT").constData(),
                static_cast<long long>(matches.size()), replacedUtf8.constData());
    return 0;
}
