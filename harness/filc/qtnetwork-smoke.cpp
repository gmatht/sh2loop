// QtNetwork smoke test for the Fil-C port.
// Build and run: harness/filc/smoke.sh network
#include <QCoreApplication>
#include <QDebug>
#include <QHostAddress>
#include <QTcpServer>

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    const QHostAddress address(QStringLiteral("127.0.0.1"));
    QTcpServer server;
    const bool listening = server.listen(address, 0);
    const quint16 port = server.serverPort();

    qInfo() << "network" << address.toString() << "listen=" << listening << "port=" << port;
    if (!listening || port == 0)
        return 1;
    return 0;
}
