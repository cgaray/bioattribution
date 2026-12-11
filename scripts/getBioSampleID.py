from __future__ import print_function

import os
import sys
import xml.dom.minidom
from xml.parsers.expat import ExpatError


def strip_quotes(path):
    if len(path) >= 2 and path[0] == path[-1] == '"':
        return path[1:-1]
    return path


IDMapPath = strip_quotes(sys.argv[1])
scriptPath = strip_quotes(sys.argv[2])

with open(os.path.join(IDMapPath, 'PRJNA_parsedID.out')) as index_file:
    xmlIndex = [line.strip() for line in index_file if line.strip()]

with open(os.path.join(scriptPath, 'BioSampleIDs.out'), 'a') as outfile:
    for BioProjectID in xmlIndex:
        XMLfile = os.path.join(IDMapPath, "BioProject" + BioProjectID + ".xml")
        if os.path.isfile(XMLfile):
            try:
                dom = xml.dom.minidom.parse(XMLfile)
                for Link in dom.getElementsByTagName('Link'):
                    ids = Link.getElementsByTagName('Id')
                    if ids and ids[0].firstChild is not None:
                        outfile.write(str(ids[0].firstChild.nodeValue) + "\n")
            except ExpatError:
                print("Ignoring BioProject " + BioProjectID)
