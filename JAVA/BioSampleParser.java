package biosampleparser;
import java.io.IOException;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.sql.Savepoint;
import java.sql.Statement;
import javax.xml.stream.XMLStreamException;
import org.w3c.dom.Element;
import java.util.Hashtable;
import java.io.BufferedReader;
import java.io.FileReader;
import java.util.Properties;
import java.io.StringReader;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import org.postgresql.PGConnection;
import org.postgresql.copy.CopyManager;

/**
 * 
 * @author WCHANG
 */
public class BioSampleParser {
    private Properties myProperties;
    
    // What follows is a list of tables which are defined in BioAttributionDB
    // Enterprise Architect file.  Each table typically has a corresponding
    // Row which represents the values.  This parser currently interprets a
    // single record from an XML file and makes all necessary updates
    // 1 row at a time.
    // After inserting the row, the row is cleared for subsequent records
    // from the XML file.
    
    private Owner_Table myOwner_Table;
    private Sample_Table mySample_Table;
    
    private Project_Table myProject_Table;
    private Project_Sample_Table myProject_Sample_Table;
    private Project_Publication_Table myProject_Publication_Table;
    
    private Cross_Reference_Table myCross_Reference_Table;
    
    private Submitter_Table mySubmitter_Table;
    
    private Collection_Table myCollection_Table;
    
    private Collection_Owner_Table myCollection_Owner_Table;
   
    private Human_Host_Table myHuman_Host_Table;
    
    private Non_Human_Host_Table myNon_Human_Host_Table;
    
    private Study_Method_Table myStudy_Method_Table;
    // The JDBC connection.
    private Connection myConnection;
    
    // The statement used to execute queries.
    private Statement myStatement;
    
 
    /**
     * initialize.  Creates all the table objects which are used for parsing
     *              the BioSample XML Format.
     */
    private void initialize(Hashtable<String,String> geoMapper,
                            Properties prop) {
        
        myProject_Table = new Project_Table();
        mySample_Table = new Sample_Table();
        myProject_Sample_Table = 
                new Project_Sample_Table(myProject_Table,mySample_Table);
        myOwner_Table= new Owner_Table(mySample_Table,myProject_Table);
        
        
        myCross_Reference_Table = new Cross_Reference_Table(mySample_Table);
        
        mySubmitter_Table = new Submitter_Table(myOwner_Table,mySample_Table);

        myCollection_Table = new Collection_Table(mySample_Table,geoMapper);

        myCollection_Owner_Table = new Collection_Owner_Table(myCollection_Table,
                                                          myOwner_Table);

        myProject_Publication_Table = 
                new Project_Publication_Table(myProject_Table);
        myHuman_Host_Table = new Human_Host_Table(mySample_Table);
        
        myNon_Human_Host_Table = new Non_Human_Host_Table(mySample_Table);
        
        myStudy_Method_Table = new Study_Method_Table(mySample_Table);
        myProperties = prop;
    }


    /**
     * Thrown for errors that make the whole load invalid (missing input,
     * lost connection, failed schema change).  The transaction is rolled
     * back and the program exits with a non-zero status.
     */
    static class FatalLoadException extends Exception {
        private static final long serialVersionUID = 1L;
        FatalLoadException(String message, Throwable cause) {
            super(message, cause);
        }
        FatalLoadException(String message) {
            super(message);
        }
    }

    // Records stored with one COPY per table per batch.  A batch that fails
    // (a duplicate id, a value PostgreSQL rejects) is rolled back and its
    // records are stored one at a time with INSERTs, as before, so a bad
    // record still only loses itself.
    static final int COPY_BATCH_RECORDS = 5000;
    private RowCollector myCollector;
    private final List<ParsedRecord> myBatch = new ArrayList<ParsedRecord>();
    // Last SERIAL id used per table, kept in step with the tables' sequences.
    // Keyed by table name.
    private final Map<String, Long> myLastIds = new HashMap<String, Long>();
    private final Map<String, String> myTablesByReference = new HashMap<String, String>();

    // Per-run counters, reported at the end of a load.
    private int myLoadedRecords;
    private int mySkippedRecords;
    private int myFailedRecords;

    /**
     * Opens filename for reading one recordName element at a time.  The file
     * is streamed rather than loaded whole, so its size does not matter.
     */
    private static XmlRecordReader openRecords(String filename, String recordName)
            throws FatalLoadException {
        try {
            return new XmlRecordReader(filename, recordName);
        } catch (XMLStreamException xse) {
            throw new FatalLoadException("Could not parse " + filename, xse);
        } catch (IOException ioe) {
            throw new FatalLoadException("Could not read " + filename, ioe);
        }
    }

    private static Element nextRecord(XmlRecordReader reader, String filename)
            throws FatalLoadException {
        try {
            return reader.next();
        } catch (XMLStreamException xse) {
            throw new FatalLoadException("Could not parse " + filename, xse);
        }
    }

    private static void closeRecords(XmlRecordReader reader) {
        try {
            reader.close();
        } catch (IOException ignored) {
        }
    }

    /**
     * Runs the SQL for one record inside a savepoint, so a failing record is
     * rolled back on its own instead of aborting the whole transaction.
     * @return true if the record was stored
     */
    private boolean executeRecord(String sql, String recordLabel) throws FatalLoadException {
        if(sql.length() == 0) {
            mySkippedRecords++;
            return false;
        }
        Savepoint lSavepoint;
        try {
            lSavepoint = myConnection.setSavepoint();
        } catch (SQLException sqle) {
            throw new FatalLoadException("Could not create savepoint", sqle);
        }
        try {
            myStatement.execute(sql);
            myConnection.releaseSavepoint(lSavepoint);
            myLoadedRecords++;
            return true;
        } catch (SQLException sqle) {
            try {
                myConnection.rollback(lSavepoint);
                myConnection.releaseSavepoint(lSavepoint);
            } catch (SQLException rollbackError) {
                throw new FatalLoadException("Could not roll back failed record " + recordLabel, rollbackError);
            }
            myFailedRecords++;
            System.out.println("Failed to store " + recordLabel + ": " + sqle.getMessage());
            return false;
        }
    }

    private static String describe(Element element, String idAttribute, String fallback) {
        if(element != null && element.hasAttribute(idAttribute)) {
            return fallback + " " + element.getAttribute(idAttribute);
        }
        return fallback;
    }

    /**
     * Builds the SQL that stores one BioSample, or returns null when the
     * record has no sample row: every other table references the sample
     * row, so without it nothing for the record can be stored.
     */
    String bioSampleSql(Element lBiosampleElement) {
        StringBuffer lSampleBuffer = mySample_Table.parseBioSampleXML(lBiosampleElement);
        if(lSampleBuffer.length() == 0) {
            return null;
        }
        StringBuffer lBuffer = new StringBuffer();
        lBuffer.append(lSampleBuffer);
        lBuffer.append(myHuman_Host_Table.parseBioSampleXML(lBiosampleElement));
        lBuffer.append(myNon_Human_Host_Table.parseBioSampleXML(lBiosampleElement));
        StringBuffer lCollectionTableBuffer = myCollection_Table.parseBioSampleXML(lBiosampleElement);
        lBuffer.append(lCollectionTableBuffer);
        lBuffer.append(mySubmitter_Table.parseBioSampleXML(lBiosampleElement));
        lBuffer.append(myOwner_Table.parseBioSampleXML(lBiosampleElement,
                mySubmitter_Table,myCollection_Owner_Table,lCollectionTableBuffer));
        lBuffer.append(myCross_Reference_Table.parseBioSampleXML(lBiosampleElement));
        lBuffer.append(myStudy_Method_Table.parseBioSampleXML(lBiosampleElement));
        return lBuffer.toString();
    }

    /**
     * Builds the SQL that stores one BioProject package, or returns null
     * when the package has no project row.
     */
    String bioProjectSql(Element lPackageElement) {
        StringBuffer lProjectBuffer = myProject_Table.parseBioProjectXML(lPackageElement);
        if(lProjectBuffer.length() == 0) {
            return null;
        }
        StringBuffer lBuffer = new StringBuffer();
        lBuffer.append(lProjectBuffer);
        lBuffer.append(myOwner_Table.parseBioProjectXML(lPackageElement));
        lBuffer.append(myProject_Publication_Table.parseBioProjectXML(lPackageElement));
        return lBuffer.toString();
    }

    /** What parsing one record produced. */
    static final class ParsedRecord {
        static final int STORE = 0, SKIP = 1, FAIL = 2;
        final int myKind;
        final String myLabel;
        final List<RowCollector.Row> myRows;
        final String myMessage;
        ParsedRecord(int kind, String label, List<RowCollector.Row> rows, String message) {
            myKind = kind;
            myLabel = label;
            myRows = rows;
            myMessage = message;
        }
    }

    /**
     * Parses every record in one split file into rows, without touching the
     * database.  Each worker thread has a parser of its own, because the
     * table classes keep the record being parsed in fields.
     */
    List<ParsedRecord> parseFile(String filename, boolean projects) throws FatalLoadException {
        if(myCollector == null) {
            myCollector = new RowCollector();
            setCollector(myCollector);
        }
        List<ParsedRecord> lResults = new ArrayList<ParsedRecord>();
        XmlRecordReader lReader = openRecords(filename, projects ? "Package" : "BioSample");
        try {
            Element lElement;
            while((lElement = nextRecord(lReader, filename)) != null) {
                String lLabel;
                if(projects) {
                    Element lArchiveElement =
                            (Element)lElement.getElementsByTagName("ArchiveID").item(0);
                    lLabel = describe(lArchiveElement, "id", "BioProject");
                } else {
                    lLabel = describe(lElement, "id", "BioSample");
                }
                myCollector.clear();
                String lSql;
                try {
                    lSql = projects ? bioProjectSql(lElement) : bioSampleSql(lElement);
                } catch (RuntimeException re) {
                    lResults.add(new ParsedRecord(ParsedRecord.FAIL, lLabel, null,
                            "Failed to parse " + lLabel + ": " + re));
                    continue;
                }
                if(lSql == null) {
                    lResults.add(new ParsedRecord(ParsedRecord.SKIP, lLabel, null, null));
                    continue;
                }
                lResults.add(new ParsedRecord(ParsedRecord.STORE, lLabel,
                        new ArrayList<RowCollector.Row>(myCollector.rows()), null));
            }
        } finally {
            closeRecords(lReader);
            myCollector.clear();
        }
        return lResults;
    }

    /** How many threads parse XML while the main thread writes to the database. */
    static int parserThreads() {
        String lValue = System.getenv("BIOATT_PARSER_THREADS");
        if(lValue != null && lValue.trim().length() > 0) {
            try {
                int lThreads = Integer.parseInt(lValue.trim());
                if(lThreads >= 1) {
                    return lThreads;
                }
            } catch (NumberFormatException ignored) {
            }
            System.out.println("Ignoring BIOATT_PARSER_THREADS=" + lValue + "; it must be a positive integer");
        }
        return Math.max(1, Math.min(8, Runtime.getRuntime().availableProcessors() - 1));
    }

    /**
     * Parses the files on worker threads, several at a time, and stores
     * their records here in file order, so the result is the same as
     * parsing them one after another.
     */
    private void parseAndStore(List<String> files, final boolean projects,
                               final Hashtable<String,String> geoMapper)
            throws FatalLoadException {
        final int lThreads = parserThreads();
        ExecutorService lPool = Executors.newFixedThreadPool(lThreads);
        final ThreadLocal<BioSampleParser> lParsers = new ThreadLocal<BioSampleParser>() {
            @Override protected BioSampleParser initialValue() {
                return new BioSampleParser(geoMapper, myProperties);
            }
        };
        try {
            List<Future<List<ParsedRecord>>> lQueue = new ArrayList<Future<List<ParsedRecord>>>();
            int lNext = 0;
            for(int i=0;i<files.size();i++) {
                // Keep a few files parsed ahead, but not the whole download.
                while(lNext < files.size() && lNext < i + 2 * lThreads) {
                    final String lFile = files.get(lNext);
                    lQueue.add(lPool.submit(new Callable<List<ParsedRecord>>() {
                        public List<ParsedRecord> call() throws FatalLoadException {
                            return lParsers.get().parseFile(lFile, projects);
                        }
                    }));
                    lNext++;
                }
                System.out.println("Parsing " + files.get(i));
                List<ParsedRecord> lRecords;
                try {
                    lRecords = lQueue.get(i).get();
                } catch (InterruptedException ie) {
                    Thread.currentThread().interrupt();
                    throw new FatalLoadException("Interrupted while parsing " + files.get(i), ie);
                } catch (ExecutionException ee) {
                    if(ee.getCause() instanceof FatalLoadException) {
                        throw (FatalLoadException)ee.getCause();
                    }
                    throw new FatalLoadException("Parsing " + files.get(i) + " failed", ee.getCause());
                }
                lQueue.set(i, null);
                for(ParsedRecord lRecord : lRecords) {
                    if(lRecord.myKind == ParsedRecord.FAIL) {
                        myFailedRecords++;
                        System.out.println(lRecord.myMessage);
                    } else if(lRecord.myKind == ParsedRecord.SKIP) {
                        mySkippedRecords++;
                    } else {
                        addToBatch(lRecord);
                    }
                }
            }
            flushBatch();
        } finally {
            lPool.shutdownNow();
        }
    }

    /**
     * Sends the table classes' rows to a RowCollector instead of building
     * INSERT statements (collector null: back to INSERTs).
     */
    private void setCollector(RowCollector collector) {
        for(TableSQL lTable : tablesInDropOrder()) {
            lTable.setCollector(collector);
        }
    }

    /**
     * Starts loading with COPY.  SERIAL ids are counted here, starting from
     * the sequences' current state.
     */
    private void startCopyLoad() throws FatalLoadException {
        for(TableSQL lTable : tablesInDropOrder()) {
            myLastIds.put(lTable.getName(), Long.valueOf(0));
            if(lTable.getSerialSequenceName() != null) {
                myTablesByReference.put(lTable.toReferencePrimaryKeyVariable(), lTable.getName());
            }
        }
        readSequences();
    }

    /** Sets myLastIds from the tables' sequences. */
    private void readSequences() throws FatalLoadException {
        for(TableSQL lTable : tablesInDropOrder()) {
            String lSequence = lTable.getSerialSequenceName();
            if(lSequence != null) {
                String lLast = queryString("SELECT CASE WHEN is_called THEN last_value ELSE last_value - 1 END FROM "
                        + lSequence);
                myLastIds.put(lTable.getName(), Long.valueOf(lLast));
            }
        }
    }

    /** Moves the tables' sequences to myLastIds. */
    private void writeSequences() throws FatalLoadException {
        for(TableSQL lTable : tablesInDropOrder()) {
            String lSequence = lTable.getSerialSequenceName();
            if(lSequence != null) {
                long lLast = myLastIds.get(lTable.getName()).longValue();
                // setval(seq, 1, false) makes the next nextval return 1.
                queryString(lLast > 0
                        ? "SELECT setval('" + lSequence + "', " + lLast + ", true)"
                        : "SELECT setval('" + lSequence + "', 1, false)");
            }
        }
    }

    /** Queues one parsed record; the batch is written once it is full. */
    private void addToBatch(ParsedRecord record) throws FatalLoadException {
        myBatch.add(record);
        if(myBatch.size() >= COPY_BATCH_RECORDS) {
            flushBatch();
        }
    }

    /**
     * Writes the queued records with one COPY per table, parent tables
     * first.  If anything in the batch is rejected, the batch is rolled back
     * and its records are stored one by one, so only the bad record fails.
     */
    private void flushBatch() throws FatalLoadException {
        if(myBatch.isEmpty()) {
            return;
        }
        Map<String, Long> lIdsBefore = new HashMap<String, Long>(myLastIds);
        boolean lStored = false;
        RowCollector.CopyBatch lBatch = new RowCollector.CopyBatch(myLastIds, myTablesByReference);
        boolean lBuilt;
        try {
            for(ParsedRecord lRecord : myBatch) {
                for(RowCollector.Row lRow : lRecord.myRows) {
                    lBatch.add(lRow);
                }
            }
            lBuilt = true;
        } catch (RuntimeException re) {
            System.out.println("A batch of " + myBatch.size() + " records could not be prepared for COPY ("
                    + re.getMessage() + "); storing them one at a time");
            lBuilt = false;
        }
        if(lBuilt) {
            Savepoint lSavepoint;
            try {
                lSavepoint = myConnection.setSavepoint();
            } catch (SQLException sqle) {
                throw new FatalLoadException("Could not create savepoint", sqle);
            }
            try {
                CopyManager lCopy = ((PGConnection)myConnection).getCopyAPI();
                TableSQL[] lOrder = tablesInDropOrder();
                for(int t=lOrder.length-1;t>=0;t--) {
                    StringBuilder lData = lBatch.myData.get(lOrder[t].getName());
                    if(lData != null) {
                        lCopy.copyIn(copyStatement(lOrder[t]), new StringReader(lData.toString()));
                    }
                }
                myConnection.releaseSavepoint(lSavepoint);
                lStored = true;
            } catch (SQLException sqle) {
                System.out.println("A batch of " + myBatch.size() + " records was rejected ("
                        + sqle.getMessage().replace('\n', ' ') + "); storing them one at a time");
                try {
                    myConnection.rollback(lSavepoint);
                    myConnection.releaseSavepoint(lSavepoint);
                } catch (SQLException rollbackError) {
                    throw new FatalLoadException("Could not roll back failed batch", rollbackError);
                }
            } catch (IOException ioe) {
                throw new FatalLoadException("COPY failed", ioe);
            }
        }
        if(lStored) {
            myLoadedRecords += myBatch.size();
        } else {
            myLastIds.clear();
            myLastIds.putAll(lIdsBefore);
            storeOneByOne();
        }
        myBatch.clear();
    }

    /**
     * Stores the queued records one at a time with the INSERT statements
     * the table classes write, using the sequences for SERIAL ids, exactly
     * as a load without COPY does.
     */
    private void storeOneByOne() throws FatalLoadException {
        writeSequences();
        for(ParsedRecord lRecord : myBatch) {
            StringBuilder lSql = new StringBuilder();
            for(RowCollector.Row lRow : lRecord.myRows) {
                lSql.append(insertStatement(lRow));
            }
            executeRecord(lSql.toString(), lRecord.myLabel);
        }
        readSequences();
    }

    /**
     * The INSERT statement TableSQL.toInsertReturningString writes for a row.
     */
    static String insertStatement(RowCollector.Row row) {
        List<TableColumn> lColumns = row.myTable.getColumns();
        StringBuilder lSql = new StringBuilder("INSERT INTO ");
        lSql.append(row.myTable.getName()).append(" (");
        for(int i=0;i<lColumns.size();i++) {
            if(i > 0) {
                lSql.append(",");
            }
            lSql.append(lColumns.get(i).getName());
        }
        lSql.append(") VALUES\n(");
        for(int i=0;i<row.myFields.length;i++) {
            if(i > 0) {
                lSql.append(", ");
            }
            Object lField = row.myFields[i];
            if(lField instanceof RowCollector.Reference) {
                lSql.append(((RowCollector.Reference)lField).myExpression);
            } else if(lField != null) {
                lSql.append("E'").append(TableRow.escapeValue((String)lField)).append("'");
            } else {
                lSql.append("DEFAULT");
            }
        }
        return lSql.append(");\n").toString();
    }

    private static String copyStatement(TableSQL table) {
        StringBuilder lSql = new StringBuilder("COPY ");
        lSql.append(table.getName()).append(" (");
        List<TableColumn> lColumns = table.getColumns();
        for(int i=0;i<lColumns.size();i++) {
            if(i > 0) {
                lSql.append(", ");
            }
            lSql.append(lColumns.get(i).getName());
        }
        return lSql.append(") FROM STDIN").toString();
    }

    /**
     * Loads the BioProject/BioSample mapping.  The file is streamed from this
     * machine (client-side COPY), so it does not need to be on the database
     * server and no superuser rights are needed.  Pairs whose project or
     * sample was not loaded are skipped instead of failing the whole load on
     * a foreign key violation.
     */
    private void parseIdMap(String mappingFile) throws FatalLoadException {
        java.io.Reader lReader = null;
        try {
            myStatement.execute("CREATE TEMP TABLE tmp_project_sample "
                    + "(project_id varchar(50), sample_id varchar(50)) ON COMMIT DROP");
            lReader = new BufferedReader(new FileReader(mappingFile));
            long lRows = ((PGConnection)myConnection).getCopyAPI().copyIn(
                    "COPY tmp_project_sample (project_id, sample_id) FROM STDIN", lReader);
            int lInserted = myStatement.executeUpdate(
                    "INSERT INTO project_sample (project_id, sample_id) "
                    + "SELECT DISTINCT t.project_id, t.sample_id FROM tmp_project_sample t "
                    + "WHERE EXISTS (SELECT 1 FROM project p WHERE p.project_id = t.project_id) "
                    + "AND EXISTS (SELECT 1 FROM sample s WHERE s.sample_id = t.sample_id)");
            System.out.println("Loaded " + lInserted + " of " + lRows
                    + " project-sample mappings (the rest name a project or sample that is not in the database)");
        } catch (SQLException sqle) {
            throw new FatalLoadException("Could not load mapping file " + mappingFile, sqle);
        } catch (IOException ioe) {
            throw new FatalLoadException("Could not read mapping file " + mappingFile, ioe);
        } finally {
            if(lReader != null) {
                try { lReader.close(); } catch (IOException ignored) { }
            }
        }
    }

    private void executeSchemaStatement(String sql) throws FatalLoadException {
        try {
            myStatement.executeUpdate(sql);
        } catch (SQLException sqle) {
            throw new FatalLoadException("Schema statement failed: " + sql, sqle);
        }
    }

    private void createTable(TableSQL table) throws FatalLoadException {
        executeSchemaStatement(table.toCreateString());
    }

    /**
     * Creates every table without its foreign key indexes; createIndexes
     * adds them after the bulk load.
     */
    private void createTablesWithoutIndexes() throws FatalLoadException {
        TableSQL[] lOrder = tablesInDropOrder();
        for(int t=lOrder.length-1;t>=0;t--) {
            executeSchemaStatement(lOrder[t].toCreateTableString());
        }
    }

    private void createIndexes() throws FatalLoadException {
        for(TableSQL lTable : tablesInDropOrder()) {
            String lSql = lTable.toCreateIndexString();
            if(lSql.length() > 0) {
                executeSchemaStatement(lSql);
            }
        }
    }

    /**
     * For debugging purposes only. (Stopped updating after myCollection_Table)
     */
    public void printCreateTables() {
        System.out.println(mySample_Table.toCreateString());
        System.out.println(myOwner_Table.toCreateString());
        System.out.println(myCross_Reference_Table.toCreateString());
        System.out.println(mySubmitter_Table.toCreateString());
        System.out.println(myCollection_Table.toCreateString());
    }
    
    /**
     * Create all the tables via the JDBC Connection.
     */
    public void createTables() throws FatalLoadException {
        createTable(mySample_Table);
        createTable(myProject_Table);
        createTable(myProject_Sample_Table);
        createTable(myProject_Publication_Table);
        createTable(myOwner_Table);
        createTable(myCross_Reference_Table);
        createTable(mySubmitter_Table);
        createTable(myCollection_Table);
        createTable(myCollection_Owner_Table);
        createTable(myHuman_Host_Table);
        createTable(myNon_Human_Host_Table);
        createTable(myStudy_Method_Table);
    }

    private void dropTable(TableSQL table) throws FatalLoadException {
        executeSchemaStatement(table.toDropString());
    }


    // Schema the new data is loaded into before it replaces the live tables.
    static final String STAGING_SCHEMA = "bioatt_load_staging";

    /**
     * Every table, in the order they can be dropped: tables that reference
     * others come before the tables they reference.
     */
    private TableSQL[] tablesInDropOrder() {
        return new TableSQL[] {
            myCross_Reference_Table,
            mySubmitter_Table,
            myCollection_Owner_Table,
            myOwner_Table,
            myNon_Human_Host_Table,
            myHuman_Host_Table,
            myCollection_Table,
            myProject_Publication_Table,
            myStudy_Method_Table,
            myProject_Sample_Table,
            mySample_Table,
            myProject_Table
        };
    }

    static String quoteIdentifier(String name) {
        return "\"" + name.replace("\"", "\"\"") + "\"";
    }

    private String queryString(String sql) throws FatalLoadException {
        try {
            java.sql.ResultSet lResult = myStatement.executeQuery(sql);
            try {
                lResult.next();
                return lResult.getString(1);
            } finally {
                lResult.close();
            }
        } catch (SQLException sqle) {
            throw new FatalLoadException("Query failed: " + sql, sqle);
        }
    }

    private long countRows(String schema, TableSQL table) throws FatalLoadException {
        return Long.parseLong(queryString("SELECT count(*) FROM "
                + quoteIdentifier(schema) + "." + table.getName()));
    }

    /**
     * Creates an empty staging schema and makes it the target of every
     * unqualified table name used by the load.  The live tables are not
     * touched (or locked) until swapStagingIntoLive.
     * @return the schema that holds the live tables
     */
    private String startStagingLoad() throws FatalLoadException {
        String lLiveSchema = queryString("SELECT current_schema()");
        if(lLiveSchema == null) {
            throw new FatalLoadException("The database user has no schema on its search_path to load into");
        }
        if(STAGING_SCHEMA.equals(lLiveSchema)) {
            throw new FatalLoadException("The live schema must not be named " + STAGING_SCHEMA);
        }
        System.out.println("Loading into schema " + STAGING_SCHEMA + "; live tables in schema "
                + lLiveSchema + " stay in use until the load succeeds.");
        // A failed run's rollback already removes its staging schema; this
        // only clears one left behind some other way.
        executeSchemaStatement("DROP SCHEMA IF EXISTS " + STAGING_SCHEMA + " CASCADE");
        executeSchemaStatement("CREATE SCHEMA " + STAGING_SCHEMA);
        executeSchemaStatement("SET LOCAL search_path TO " + STAGING_SCHEMA);
        createTablesWithoutIndexes();
        startCopyLoad();
        return lLiveSchema;
    }

    /**
     * Replaces the live tables with the staging tables.  Runs in the same
     * transaction as the load, so the old tables stay as they are unless the
     * whole load commits.  Readers are blocked only for this step, not for
     * the hours the load takes.
     */
    private void swapStagingIntoLive(String liveSchema) throws FatalLoadException {
        long lSamples = countRows(STAGING_SCHEMA, mySample_Table);
        long lProjects = countRows(STAGING_SCHEMA, myProject_Table);
        System.out.println("Staged " + lSamples + " samples and " + lProjects + " projects");
        if(lSamples == 0 || lProjects == 0) {
            throw new FatalLoadException("The load produced no samples or no projects; "
                    + "keeping the existing data instead of replacing it");
        }
        String lLive = quoteIdentifier(liveSchema);
        for(TableSQL lTable : tablesInDropOrder()) {
            // No CASCADE: if a view depends on a live table, the swap fails
            // and is rolled back rather than silently dropping the view.
            executeSchemaStatement("DROP TABLE IF EXISTS " + lLive + "." + lTable.getName());
        }
        for(TableSQL lTable : tablesInDropOrder()) {
            // Moves the table's indexes and its SERIAL sequence with it.
            executeSchemaStatement("ALTER TABLE " + STAGING_SCHEMA + "." + lTable.getName()
                    + " SET SCHEMA " + lLive);
        }
        executeSchemaStatement("DROP SCHEMA " + STAGING_SCHEMA);
        System.out.println("Replaced the live tables in schema " + liveSchema);
    }

    /**
     * Drops each table defined by the parser over the JDBC Connection.
     * The bridge tables are dropped first.
     */
    public void dropTables() throws FatalLoadException {
        dropTable(myCross_Reference_Table);
        dropTable(mySubmitter_Table);
        dropTable(myCollection_Owner_Table);
        dropTable(myOwner_Table);
        dropTable(myNon_Human_Host_Table);
        dropTable(myHuman_Host_Table);
        dropTable(myCollection_Table);
        dropTable(myProject_Publication_Table);
        dropTable(myStudy_Method_Table);
        dropTable(myProject_Sample_Table);
        dropTable(mySample_Table);
        dropTable(myProject_Table);
    }
    
    /**
     * Establishes the JDBC Connection to the database.  Everything done
     * through this connection is one transaction, committed by
     * commitAndClose.
     */
    public void connectToDatabase() throws FatalLoadException {
        try {
            Class.forName("org.postgresql.Driver");
        } catch (ClassNotFoundException e) {
            throw new FatalLoadException("Where is your PostgreSQL JDBC Driver? "
                                         + "Include it in your classpath!", e);
        }
        String lServer=myProperties.getProperty("SERVERNAME");
        String lDb=myProperties.getProperty("DATABASE_NAME");
        String lUsername=myProperties.getProperty("USERNAME");
        String lPassword=myProperties.getProperty("PASSWORD");
        if(lServer == null || lDb == null || lUsername == null) {
            throw new FatalLoadException("SERVERNAME, DATABASE_NAME and USERNAME must be set in the configuration file");
        }
        try {
            myConnection = DriverManager.getConnection(
                "jdbc:postgresql://"+lServer+"/"+lDb,lUsername, lPassword);
            myConnection.setAutoCommit(false);
            myStatement = myConnection.createStatement();
        } catch (SQLException sqle) {
            closeQuietly();
            throw new FatalLoadException("Could not connect to the database", sqle);
        }
        System.out.println("Connected.");
    }

    /**
     * Commits the transaction and closes the JDBC Connection.
     */
    public void commitAndClose() throws FatalLoadException {
        if(myConnection == null) {
            return;
        }
        try {
            myConnection.commit();
        } catch (SQLException sqle) {
            throw new FatalLoadException("Could not commit", sqle);
        } finally {
            closeQuietly();
        }
    }

    /**
     * Rolls back anything not yet committed and closes the connection.
     */
    public void closeQuietly() {
        if(myConnection != null) {
            try {
                myConnection.rollback();
            } catch (SQLException ignored) {
            }
            try {
                if(myStatement != null) {
                    myStatement.close();
                }
                myConnection.close();
            } catch (SQLException ignored) {
            }
        }
        myStatement=null;
        myConnection=null;
    }
    
    /**
     * Default constructor which initializes everything.
     */
    public BioSampleParser(Hashtable<String,String> geoMapper,Properties prop) {
        initialize(geoMapper,prop);
    }

    public static void usage() {
        System.out.println("usage: BioSampleParser rebuilddb <configfile>");
        System.out.println("       Drops all tables and re-creates them empty.  Deletes all data; loadnewdata does not need it.");
        System.out.println("   or: BioSampleParser loadnewdata <samplenum> <sampleprefix> <projectnum> <projectprefix> <mappath> <geomapfile> <configfile>");
        System.out.println("       Loads the files specified into new tables and, only if that succeeds,");
        System.out.println("       replaces the existing tables with them.  On failure the existing data is kept.");
        System.out.println("where  <samplenum> is the number of XML files containing BioSample XML data");
        System.out.println("       <sampleprefix> is the absolute path and prefix of XML files containing BioSample XML data");
        System.out.println("       The files would be named <sampleprefix>0.xml thru <sampleprefix><samplenum>-1.xml (or .xml.gz)");
        System.out.println("       <projectnum> is the number of XML files containing BioProject XML data");
        System.out.println("       <projectprefix> is the absolute path and prefix of XML files containing BioProject XML data");
        System.out.println("       The files would be named <projectprefix>0.xml thru <projectprefix><projectnum>-1.xml (or .xml.gz)");
        System.out.println("       <mappath> is the file containing the mapping between BioProject ids and BioSample ids.");
        System.out.println("       <geomapfile> is the tab-separated file mapping geo_loc_name values to normalized names.");
        System.out.println("       <configfile> is the config.properties file written by install.py.");
    }

    public static Hashtable<String,String> loadGeoMapper(String filename) throws FatalLoadException {
        Hashtable<String,String> lGeoMapper = new Hashtable<String,String>();
        BufferedReader lReader = null;
        try {
            lReader = new BufferedReader(new FileReader(filename));
            String lLine=lReader.readLine();
            int lLineNumber = 1;
            while(lLine != null) {
               String []lKey_and_Value = lLine.split("\t");
               if(lKey_and_Value.length >= 2) {
                   lGeoMapper.put(lKey_and_Value[0],lKey_and_Value[1]);
               } else if(lLine.trim().length() > 0) {
                   System.out.println("Ignoring malformed line " + lLineNumber + " in " + filename);
               }
               lLine=lReader.readLine();
               lLineNumber++;
            }
        } catch(IOException ioe) {
            throw new FatalLoadException("Could not read geo mapping file " + filename, ioe);
        } finally {
            if(lReader != null) {
                try { lReader.close(); } catch (IOException ignored) { }
            }
        }
        return lGeoMapper; 
    }

    public static Properties loadProperties(String filename) throws FatalLoadException {
        Properties lProp = new Properties();
        FileReader lReader = null;
        try {
            lReader = new FileReader(filename);
            lProp.load(lReader); 
        } catch(IOException ioe) {
            throw new FatalLoadException("Could not read configuration file " + filename, ioe);
        } finally {
            if(lReader != null) {
                try { lReader.close(); } catch (IOException ignored) { }
            }
        }
        return lProp; 
    }

    /**
     * The name of split file number i: <prefix>i.xml.gz as DataSplit.sh
     * writes it, or <prefix>i.xml if only a plain file is there.
     */
    static String splitFileName(String prefix, int i) {
        String lPlain = prefix + i + ".xml";
        if(new java.io.File(lPlain + ".gz").isFile()) {
            return lPlain + ".gz";
        }
        return lPlain;
    }

    private static int parseCount(String value, String name) throws FatalLoadException {
        try {
            int lCount = Integer.parseInt(value);
            if(lCount < 0) {
                throw new FatalLoadException(name + " must not be negative: " + value);
            }
            return lCount;
        } catch (NumberFormatException nfe) {
            throw new FatalLoadException(name + " must be a valid integer: " + value, nfe);
        }
    }

    /**
     * Replaces the contents of the database with the given files.  The data
     * is loaded into fresh tables in a staging schema, which replace the live
     * tables only once everything has loaded.  All of it is one transaction,
     * so if anything fatal goes wrong (including the JVM dying) the previous
     * data is left untouched and the staging schema disappears with the
     * rollback.
     */
    private static void loadNewData(String[] args) throws FatalLoadException {
        int lNumOfBioSampleFiles = parseCount(args[1], "Number of BioSample files");
        String lBioSampleFileName = args[2];
        int lNumOfBioProjectFiles = parseCount(args[3], "Number of BioProject files");
        String lBioProjectFileName = args[4];
        String lBioProjectBioSampleIDMapping = args[5];
        Hashtable<String,String> lGeoMapper=loadGeoMapper(args[6]);
        Properties lProp = loadProperties(args[7]);
        BioSampleParser lParser = new BioSampleParser(lGeoMapper,lProp);
        lParser.connectToDatabase();
        try {
            String lLiveSchema = lParser.startStagingLoad();
            List<String> lSampleFiles = new ArrayList<String>();
            for(int i=0;i<lNumOfBioSampleFiles;i++) {
                lSampleFiles.add(splitFileName(lBioSampleFileName, i));
            }
            List<String> lProjectFiles = new ArrayList<String>();
            for(int i=0;i<lNumOfBioProjectFiles;i++) {
                lProjectFiles.add(splitFileName(lBioProjectFileName, i));
            }
            System.out.println("Parsing with " + parserThreads() + " thread(s)");
            lParser.parseAndStore(lSampleFiles, false, lGeoMapper);
            lParser.parseAndStore(lProjectFiles, true, lGeoMapper);
            // Leave the sequences where INSERTs would have left them.
            lParser.writeSequences();
            lParser.createIndexes();
            lParser.parseIdMap(lBioProjectBioSampleIDMapping);
            System.out.println("Loaded " + lParser.myLoadedRecords + " records");
            System.out.println("Skipped " + lParser.mySkippedRecords + " records with no usable data");
            System.out.println("Failed " + lParser.myFailedRecords + " records (see messages above)");
            lParser.swapStagingIntoLive(lLiveSchema);
            lParser.commitAndClose();
        } finally {
            lParser.closeQuietly();
        }
    }

    private static void rebuildDatabase(String[] args) throws FatalLoadException {
        Properties lProp = loadProperties(args[1]);
        BioSampleParser lParser = new BioSampleParser(new Hashtable<String,String>(),lProp);
        lParser.connectToDatabase();
        try {
            lParser.dropTables();
            lParser.createTables();
            lParser.commitAndClose();
        } finally {
            lParser.closeQuietly();
        }
    }

    /**
     * Connects to the database, drops all existing tables,
     * creates all necessary tables, reads the BioSample and BioProject XML
     * files one record at a time, and turns each record into a series of
     * SQL statements which are used to update the database.
     * 
     * @param args the command line arguments
     */
    public static void main(String[] args) {
        String lFunction = (args.length > 0) ? args[0] : "";
        try {
            if("loadnewdata".equals(lFunction) && args.length == 8) {
                loadNewData(args);
            } else if ("rebuilddb".equals(lFunction) && args.length == 2) {
                rebuildDatabase(args);
            } else {
                usage();
                System.exit(2);
            }
        } catch (FatalLoadException fle) {
            System.err.println("ERROR: " + fle.getMessage());
            if(fle.getCause() != null) {
                fle.getCause().printStackTrace();
            }
            System.exit(1);
        }
    }
}
