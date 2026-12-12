package dev.phonestation;

import java.nio.file.Path;
import java.util.List;

/** 已经授权的 Shizuku 列目录。空着就用应用自己的 stat。测试可以换掉。 */
final class DirectorySpeed {
    interface Source {
        /** 这一层的全部孩子。null 表示这次用不了快列表。 */
        List<DirectoryListing.Item> list(Path directory);
    }

    static volatile Source source;

    private DirectorySpeed() {}
}
