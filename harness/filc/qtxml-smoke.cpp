// QtXml smoke test for the Fil-C port.
// Build and run: harness/filc/smoke.sh xml
#include <QCoreApplication>
#include <QDebug>
#include <QDomDocument>
#include <QString>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    QDomDocument doc;
    const bool parsed = bool(doc.setContent(QStringLiteral("<a><b>hi</b></a>")));
    const QString text = parsed ? doc.documentElement().firstChild().toElement().text() : QString();

    qInfo() << "xml" << "parsed=" << parsed << "text=" << text;
    if (!parsed || text != QStringLiteral("hi"))
        return 1;
    return 0;
}
