package biosampleparser;
import java.io.BufferedInputStream;
import java.io.Closeable;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.zip.GZIPInputStream;
import javax.xml.parsers.DocumentBuilderFactory;
import javax.xml.parsers.ParserConfigurationException;
import javax.xml.stream.XMLInputFactory;
import javax.xml.stream.XMLStreamConstants;
import javax.xml.stream.XMLStreamException;
import javax.xml.stream.XMLStreamReader;
import org.w3c.dom.Document;
import org.w3c.dom.Element;
import org.w3c.dom.Node;
import org.w3c.dom.NodeList;

/**
 * Reads an XML file one record at a time.
 *
 * The file is streamed with StAX, and only the record being read is built
 * into a DOM Element, so memory use depends on the size of one record, not
 * on the size of the file.  Each record gets a small Document of its own,
 * which can be garbage collected as soon as the caller is done with it.
 *
 * The Element built for a record looks the same to the table classes as the
 * one a whole-file DocumentBuilder parse would have given: names are not
 * namespace-processed, xmlns declarations are kept as attributes, adjacent
 * character data is merged into one Text node, and CDATA sections, comments
 * and processing instructions are kept as their own nodes.
 *
 * Records are returned in the same order as
 * documentElement.getElementsByTagName(recordName): document order, with a
 * record nested inside another record returned after its parent.
 */
public class XmlRecordReader implements Closeable {
    private final String myRecordName;
    private final InputStream myInput;
    private final XMLStreamReader myReader;
    private final DocumentBuilderFactory myDocumentBuilderFactory;
    // Records nested inside the last record read, still to be returned.
    private final Deque<Element> myPending = new ArrayDeque<Element>();
    private int myDepth = 0;

    public XmlRecordReader(String filename, String recordName)
            throws IOException, XMLStreamException {
        myRecordName = recordName;
        myDocumentBuilderFactory = DocumentBuilderFactory.newInstance();
        XMLInputFactory lFactory = XMLInputFactory.newInstance();
        // Match DocumentBuilderFactory's defaults: no namespace processing,
        // entities expanded, CDATA kept apart from the text around it.
        lFactory.setProperty(XMLInputFactory.IS_NAMESPACE_AWARE, Boolean.FALSE);
        lFactory.setProperty(XMLInputFactory.IS_COALESCING, Boolean.FALSE);
        lFactory.setProperty(XMLInputFactory.IS_REPLACING_ENTITY_REFERENCES, Boolean.TRUE);
        try {
            // The JDK parser reports CDATA as plain characters unless asked.
            lFactory.setProperty("http://java.sun.com/xml/stream/properties/report-cdata-event",
                                 Boolean.TRUE);
        } catch (IllegalArgumentException unsupported) {
            // Another StAX implementation: CDATA will be read as text.
        }
        // DataSplit.sh writes gzip-compressed chunks (<prefix>N.xml.gz).
        InputStream lFile = new FileInputStream(filename);
        if(filename.endsWith(".gz")) {
            try {
                lFile = new GZIPInputStream(lFile, 65536);
            } catch (IOException ioe) {
                lFile.close();
                throw ioe;
            }
        }
        myInput = new BufferedInputStream(lFile, 65536);
        try {
            myReader = lFactory.createXMLStreamReader(myInput);
        } catch (XMLStreamException xse) {
            myInput.close();
            throw xse;
        }
    }

    /**
     * Returns the next record, or null at the end of the file.
     */
    public Element next() throws XMLStreamException {
        if(!myPending.isEmpty()) {
            return myPending.removeFirst();
        }
        while(myReader.hasNext()) {
            int lEvent = myReader.next();
            if(lEvent == XMLStreamConstants.START_ELEMENT) {
                myDepth++;
                // The root element itself is never a record, as with
                // getElementsByTagName on the document element.
                if(myDepth > 1 && myRecordName.equals(qualifiedName())) {
                    Element lRecord = readElement();
                    myDepth--;
                    NodeList lNested = lRecord.getElementsByTagName(myRecordName);
                    for(int i = 0, n = lNested.getLength(); i < n; i++) {
                        myPending.addLast((Element)lNested.item(i));
                    }
                    return lRecord;
                }
            } else if(lEvent == XMLStreamConstants.END_ELEMENT) {
                myDepth--;
            }
        }
        return null;
    }

    /**
     * Builds the element the reader is positioned on, and everything inside
     * it, into a new Document.  Leaves the reader on its END_ELEMENT.
     */
    private Element readElement() throws XMLStreamException {
        Document lDocument;
        try {
            lDocument = myDocumentBuilderFactory.newDocumentBuilder().newDocument();
        } catch (ParserConfigurationException pce) {
            throw new XMLStreamException("Could not create a DOM document", pce);
        }
        Element lRoot = startElement(lDocument);
        lDocument.appendChild(lRoot);
        Node lCurrent = lRoot;
        int lDepth = 1;
        while(lDepth > 0) {
            int lEvent = myReader.next();
            switch(lEvent) {
                case XMLStreamConstants.START_ELEMENT:
                    Element lChild = startElement(lDocument);
                    lCurrent.appendChild(lChild);
                    lCurrent = lChild;
                    lDepth++;
                    break;
                case XMLStreamConstants.END_ELEMENT:
                    lCurrent = lCurrent.getParentNode();
                    lDepth--;
                    break;
                case XMLStreamConstants.CHARACTERS:
                case XMLStreamConstants.SPACE:
                    appendText(lDocument, lCurrent, myReader.getText());
                    break;
                case XMLStreamConstants.CDATA:
                    lCurrent.appendChild(lDocument.createCDATASection(myReader.getText()));
                    break;
                case XMLStreamConstants.COMMENT:
                    lCurrent.appendChild(lDocument.createComment(myReader.getText()));
                    break;
                case XMLStreamConstants.PROCESSING_INSTRUCTION:
                    lCurrent.appendChild(lDocument.createProcessingInstruction(
                            myReader.getPITarget(), myReader.getPIData()));
                    break;
                case XMLStreamConstants.ENTITY_REFERENCE:
                    // Only reported for an entity that could not be expanded.
                    appendText(lDocument, lCurrent, myReader.getText());
                    break;
                default:
                    break;
            }
        }
        return lRoot;
    }

    /**
     * StAX may hand over one run of text in several pieces; DOM keeps it as
     * one Text node.
     */
    private static void appendText(Document document, Node parent, String text) {
        if(text == null || text.length() == 0) {
            return;
        }
        Node lLast = parent.getLastChild();
        if(lLast != null && lLast.getNodeType() == Node.TEXT_NODE) {
            lLast.setNodeValue(lLast.getNodeValue() + text);
        } else {
            parent.appendChild(document.createTextNode(text));
        }
    }

    private Element startElement(Document document) {
        Element lElement = document.createElement(qualifiedName());
        for(int i = 0, n = myReader.getNamespaceCount(); i < n; i++) {
            String lPrefix = myReader.getNamespacePrefix(i);
            String lName = (lPrefix == null || lPrefix.length() == 0)
                    ? "xmlns" : "xmlns:" + lPrefix;
            lElement.setAttribute(lName, myReader.getNamespaceURI(i));
        }
        for(int i = 0, n = myReader.getAttributeCount(); i < n; i++) {
            lElement.setAttribute(qualify(myReader.getAttributePrefix(i),
                                          myReader.getAttributeLocalName(i)),
                                  myReader.getAttributeValue(i));
        }
        return lElement;
    }

    private String qualifiedName() {
        return qualify(myReader.getPrefix(), myReader.getLocalName());
    }

    private static String qualify(String prefix, String localName) {
        if(prefix == null || prefix.length() == 0) {
            return localName;
        }
        return prefix + ":" + localName;
    }

    public void close() throws IOException {
        try {
            myReader.close();
        } catch (XMLStreamException ignored) {
        }
        myInput.close();
    }
}
