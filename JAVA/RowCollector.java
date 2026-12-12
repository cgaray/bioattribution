package biosampleparser;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Collects the rows that the table classes would otherwise write as INSERT
 * statements, so that a batch of records can be stored with one COPY per
 * table instead of one round trip per record.
 *
 * Rows are kept in the order the INSERT statements would have run.  A SERIAL
 * id left to DEFAULT is assigned when the batch is written, in that order,
 * and a currval(...) reference resolves to the id most recently assigned for
 * that table, so the ids come out the same as with the INSERTs.
 */
public class RowCollector {
    /** Stands in for the INSERT SQL while a collector is set. */
    static final String PLACEHOLDER = "/*copy*/\n";

    /** A column set with TableRow.setVariable, such as currval('owner_owner_id_seq'). */
    static final class Reference {
        final String myExpression;
        Reference(String expression) {
            myExpression = expression;
        }
    }

    static final class Row {
        final TableSQL myTable;
        final Object[] myFields;
        Row(TableSQL table, Object[] fields) {
            myTable = table;
            myFields = fields;
        }
    }

    private final List<Row> myRows = new ArrayList<Row>();

    public void add(TableSQL table, Object[] fields) {
        myRows.add(new Row(table, fields));
    }

    public List<Row> rows() {
        return myRows;
    }

    public void clear() {
        myRows.clear();
    }

    /**
     * Assigns SERIAL ids and turns a batch of rows into COPY text, one
     * StringBuilder per table.
     */
    static final class CopyBatch {
        // Keyed by table name: rows come from the table objects of whichever
        // parser thread read them.
        // Last id handed out per table, as the table's sequence would have it.
        private final Map<String, Long> myLastIds;
        // currval(...) expression -> table name.
        private final Map<String, String> myTablesByReference;
        final Map<String, StringBuilder> myData = new LinkedHashMap<String, StringBuilder>();

        CopyBatch(Map<String, Long> lastIds, Map<String, String> tablesByReference) {
            myLastIds = lastIds;
            myTablesByReference = tablesByReference;
        }

        void add(Row row) {
            List<TableColumn> lColumns = row.myTable.getColumns();
            String lName = row.myTable.getName();
            StringBuilder lOut = myData.get(lName);
            if(lOut == null) {
                lOut = new StringBuilder();
                myData.put(lName, lOut);
            }
            for(int i=0;i<row.myFields.length;i++) {
                if(i > 0) {
                    lOut.append('\t');
                }
                Object lField = row.myFields[i];
                TableColumn lColumn = lColumns.get(i);
                if(lField == null && lColumn.isAutoIncrement() && lColumn.isPrimaryKey()) {
                    long lId = myLastIds.get(lName) + 1;
                    myLastIds.put(lName, lId);
                    lOut.append(lId);
                } else if(lField == null) {
                    lOut.append("\\N");
                } else if(lField instanceof Reference) {
                    String lExpression = ((Reference)lField).myExpression;
                    String lTable = myTablesByReference.get(lExpression);
                    if(lTable == null) {
                        throw new IllegalStateException("Unknown SQL expression " + lExpression);
                    }
                    long lId = myLastIds.get(lTable);
                    if(lId == 0) {
                        // currval before any nextval: the INSERT would fail.
                        throw new IllegalStateException(lExpression + " has no value yet");
                    }
                    lOut.append(lId);
                } else {
                    appendCopyText(lOut, (String)lField);
                }
            }
            lOut.append('\n');
        }

        /** Escapes a value for COPY's text format. */
        static void appendCopyText(StringBuilder out, String value) {
            for(int i=0;i<value.length();i++) {
                char c = value.charAt(i);
                switch(c) {
                    case '\\': out.append("\\\\"); break;
                    case '\t': out.append("\\t"); break;
                    case '\n': out.append("\\n"); break;
                    case '\r': out.append("\\r"); break;
                    case '\u0000': break;
                    default: out.append(c);
                }
            }
        }
    }
}
