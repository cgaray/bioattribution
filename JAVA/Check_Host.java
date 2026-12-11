package biosampleparser;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;

/**
 *
 * @author WCHANG
 */
public class Check_Host {

    // The following is a list of strings determined to represent a 
    // human host.  There may be others.  Matching ignores case, surrounding
    // whitespace and surrounding double quotes.
    private static final Set<String> myHumanSet = new HashSet<String>();
    static {
        for(String lHost : Arrays.asList("Homo sapiens",
                            "human",
                            "Hospitalized patient",
                            "Non-hospitalized person",
                            "healthy un-inoculated individuals",
                            "Human B-Cells",
                            "Human, male, child",
                            "Human gut metagenome",
                            "homo sapiens, soil",
                            "Healthy Human Human infant",
                            "Homo sapiens (phaeohyphomycosis of the brain)",
                            "Human-Oral",
                            "Human sapiens",
                            "Human milk metagenome",
                            "Environment (human-associated)",
                            "human anorexic",
                            "human (infant)",
                            "Human Healthy Control",
                            "Homo sapiens sapiens",
                            "Human blood, renal transplant",
                            "Human being",
                            "H.sapiens",
                            "human metagenome",
                            "Homo sapiense",
                            "Water, humans",
                            "Homo_sapiens",
                            "Homo sapiens (brain abscess)",
                            "human sputum",
                            "Homo sapiens (Human)",
                            "Human skin",
                            "Human Patient",
                            "human scalp",
                            "Human Endothelial Cells",
                            "human obese",
                            "Homo sapiens, freshwater",
                            "SMC_human",
                            "Homo sapiens, infants")) {
            myHumanSet.add(normalize(lHost));
        }
    }

    private static String normalize(String host) {
        String lHost = host.trim();
        if(lHost.length() >= 2 && lHost.startsWith("\"") && lHost.endsWith("\"")) {
            lHost = lHost.substring(1, lHost.length()-1).trim();
        }
        return lHost.toLowerCase(Locale.ROOT);
    }

    public static boolean isHuman(String specificHost) {
        if(specificHost == null) {
            return false;
        }
        return myHumanSet.contains(normalize(specificHost));
    }
}
