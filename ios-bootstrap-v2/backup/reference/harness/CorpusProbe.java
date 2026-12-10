import com.cydoniancitizen.bingee.data.importexport.BackupJsonCodec;
import com.cydoniancitizen.bingee.data.importexport.BackupParseResult;
import com.cydoniancitizen.bingee.data.importexport.BackupValidationResult;
import com.cydoniancitizen.bingee.data.importexport.BackupValidator;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;

public final class CorpusProbe {
    public static void main(String[] args) throws Exception {
        List<Path> paths = new ArrayList<>();
        for (String arg : args) {
            try (var files = Files.walk(Path.of(arg))) {
                paths.addAll(files.filter(path -> path.toString().endsWith(".json")).sorted().toList());
            }
        }
        LocalDate today = LocalDate.parse("2026-06-02");
        Instant now = Instant.parse("2026-06-02T12:00:00Z");
        for (Path path : paths) {
            try (InputStream input = Files.newInputStream(path)) {
                var parsed = BackupJsonCodec.INSTANCE.parse(input, 52_428_800);
                String actual;
                if (parsed instanceof BackupParseResult.Failure failure) {
                    actual = failure.getFailure().getKind().name();
                } else {
                    var document = ((BackupParseResult.Success) parsed).getDocument();
                    var validated = BackupValidator.INSTANCE.validate(document, today, now);
                    if (validated instanceof BackupValidationResult.Failure failure) {
                        actual = failure.getFailure().getKind().name();
                    } else {
                        actual = "ACCEPTED";
                    }
                }
                System.out.printf("%s\t%s\t%d%n", path.getFileName(), actual, Files.size(path));
            }
        }
    }
}
