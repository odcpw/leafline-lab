//! Native SQLite adapter. The schema, parameter order, transactions, and row
//! validation belong to the reader and are shared with the FrankenSQLite arm.
use rusqlite::{
    Result, params_from_iter,
    types::{Assign, ToSql, ValueRef},
};

#[derive(Clone)]
pub enum Value {
    Integer(i64),
    Text(String),
}
impl Value {
    pub fn as_text(&self) -> Option<&str> {
        if let Self::Text(text) = self {
            Some(text)
        } else {
            None
        }
    }
    pub fn as_integer(&self) -> Option<i64> {
        if let Self::Integer(n) = self {
            Some(*n)
        } else {
            None
        }
    }
}
impl From<i64> for Value {
    fn from(v: i64) -> Self {
        Self::Integer(v)
    }
}
impl From<&str> for Value {
    fn from(v: &str) -> Self {
        Self::Text(v.to_owned())
    }
}
impl ToSql for Value {
    fn to_sql(&self, a: Assign<'_>) -> Result<()> {
        match self {
            Self::Integer(v) => v.to_sql(a),
            Self::Text(v) => v.to_sql(a),
        }
    }
}
pub type Row = Vec<Value>;
pub struct Connection(rusqlite::Connection);

impl Connection {
    pub fn open_sync(path: String) -> Result<Self> {
        rusqlite::Connection::open(path).map(Self)
    }
    pub fn execute_batch_sync(&self, sql: &str) -> Result<()> {
        self.0.execute_batch(sql)
    }
    pub fn begin_transaction_sync(&self) -> Result<()> {
        self.0.execute_batch("BEGIN IMMEDIATE")
    }
    pub fn commit_transaction_sync(&self) -> Result<()> {
        self.0.execute_batch("COMMIT")
    }
    pub fn rollback_transaction_sync(&self) -> Result<()> {
        self.0.execute_batch("ROLLBACK")
    }
    pub fn execute_with_params_sync(&self, sql: &str, args: &[Value]) -> Result<usize> {
        self.0.prepare_cached(sql)?.execute(params_from_iter(args))
    }
    pub fn query_sync(&self, sql: &str) -> Result<Vec<Row>> {
        self.query_with_params_sync(sql, &[])
    }
    pub fn query_with_params_sync(&self, sql: &str, args: &[Value]) -> Result<Vec<Row>> {
        let mut stmt = self.0.prepare_cached(sql)?;
        let n = stmt.column_count();
        stmt.query_map(params_from_iter(args), |row| {
            (0..n)
                .map(|index| match row.get_ref(index)? {
                    ValueRef::Integer(i) => Ok(Value::Integer(i)),
                    ValueRef::Text(_) => row.get(index).map(Value::Text),
                    value => Err(rusqlite::Error::InvalidColumnType(
                        index,
                        row.as_ref().column_name(index)?.to_owned(),
                        value.data_type(),
                    )),
                })
                .collect()
        })?
        .collect()
    }
}
