// QtSql smoke test for the Fil-C port.
// Build and run: harness/filc/smoke.sh sql
#include <QCoreApplication>
#include <QDebug>
#include <QSqlDatabase>
#include <QSqlError>
#include <QSqlQuery>
#include <QStringList>
#include <QtPlugin>

Q_IMPORT_PLUGIN(QSQLiteDriverPlugin)

int main(int argc, char **argv)
{
    QCoreApplication app(argc, argv);

    const QStringList drivers = QSqlDatabase::drivers();
    if (!drivers.contains(QStringLiteral("QSQLITE"))) {
        qWarning() << "sql: QSQLITE driver missing, drivers=" << drivers;
        return 1;
    }

    QSqlDatabase db = QSqlDatabase::addDatabase(QStringLiteral("QSQLITE"));
    db.setDatabaseName(QStringLiteral(":memory:"));
    if (!db.open()) {
        qWarning() << "sql: cannot open QSQLITE:" << db.lastError().text();
        return 2;
    }

    QSqlQuery query(db);
    if (!query.exec(QStringLiteral("create table smoke (id integer, name text)"))) {
        qWarning() << "sql: create failed:" << query.lastError().text();
        return 3;
    }
    if (!query.prepare(QStringLiteral("insert into smoke (id, name) values (?, ?)"))) {
        qWarning() << "sql: prepare failed:" << query.lastError().text();
        return 4;
    }
    query.addBindValue(7);
    query.addBindValue(QStringLiteral("filc"));
    if (!query.exec()) {
        qWarning() << "sql: insert failed:" << query.lastError().text();
        return 5;
    }

    if (!query.exec(QStringLiteral("select id, name from smoke")) || !query.next()) {
        qWarning() << "sql: select failed:" << query.lastError().text();
        return 6;
    }
    const int id = query.value(0).toInt();
    const QString name = query.value(1).toString();
    qInfo() << "sql" << "drivers=" << drivers << "id=" << id << "name=" << name;
    if (id != 7 || name != QStringLiteral("filc"))
        return 7;
    return 0;
}
