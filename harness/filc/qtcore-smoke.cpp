// QtCore smoke test for the Fil-C port.
#include <QCoreApplication>
#include <QByteArray>
#include <QEventLoop>
#include <QModelIndex>
#include <QRandomGenerator>
#include <QString>
#include <QTimer>
#include <QVariant>
#include <QDebug>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    const QString text = QStringLiteral("hello");
    const QByteArray bytes = text.toUtf8();
    const QVariant number = 42;
    const QVariant stringVariant = text;
    const QModelIndex emptyIndex;
    const QVariant indexVariant = emptyIndex;

    const QString out = QStringLiteral("%1 %2 %3")
                            .arg(text)
                            .arg(number.toInt())
                            .arg(stringVariant.toString());

    const quint32 randomValue = QRandomGenerator::global()->generate();

    QEventLoop loop;
    QTimer::singleShot(0, &loop, &QEventLoop::quit);
    loop.exec();

    qInfo().noquote() << out << "bytes=" + QString::number(bytes.size())
                      << "random=" + QString::number(randomValue)
                      << "indexValid=" + QString::number(emptyIndex.isValid())
                      << "variantIndex=" + QString::fromLatin1(indexVariant.typeName());

    if (text != QStringLiteral("hello") || bytes != QByteArray("hello"))
        return 1;
    if (number.toInt() != 42 || stringVariant.toString() != text)
        return 2;
    if (emptyIndex.isValid() || indexVariant.typeName() != QByteArray("QModelIndex"))
        return 3;
    return 0;
}
