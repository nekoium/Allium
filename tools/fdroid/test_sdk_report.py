"""Reduced AGP 9.3.1 textproto with a real coordinate, digest and no-digest row."""
import unittest

from sdk_report import HEADER, raw_rows

REPORT = HEADER + r'''library {
  maven_library {
    groupId: "org.jetbrains.kotlin"
    artifactId: "kotlin-stdlib"
    version: "2.4.20"
  }
  digests {
    sha256: "\"&\336F=0\235JU\000\244\2012\v=\352QZi\201\334\256\035\357S\037\274\025\210\204\342_"
  }
  repo_index {
    value: 1
  }
}
library {
  maven_library {
    groupId: "androidx.annotation"
    artifactId: "annotation"
    version: "1.10.0"
  }
  repo_index {
  }
}
library_dependencies {
  library_dep_index: 1
}
module_dependencies {
  module_name: "base"
  dependency_index: 0
}
repositories {
  maven_repo {
    url: "https://dl.google.com/dl/android/maven2/"
  }
}
repositories {
  maven_repo {
    url: "https://repo.maven.apache.org/maven2/"
  }
}
'''


class ReportTests(unittest.TestCase):
    def test_binary_digest_and_absence(self):
        self.assertEqual(raw_rows(REPORT), [
            ('org.jetbrains.kotlin:kotlin-stdlib:2.4.20',
             '2226de463d309d4a5500a481320b3dea515a6981dcae1def531fbc158884e25f'),
            ('androidx.annotation:annotation:1.10.0', '-'),
        ])

    def test_malformed_textproto(self):
        for old, new in [('kotlin-stdlib', 'kotlin:stdlib'), ('2.4.20', ''),
                         (r'\336', ''), (r'\336', r'\400'), (r'\336', 'more'),
                         ('sha256:', 'md5:'), ('value: 1', 'value: 2'),
                         ('dependency_index: 0', 'dependency_index: 2'),
                         ('module_dependencies', 'ERROR: report generation failed'),
                         ('repositories {', 'repositories { extra')]:
            with self.subTest(old=old, new=new), self.assertRaises(ValueError):
                raw_rows(REPORT.replace(old, new, 1))
        for text in (HEADER, REPORT[:-3], REPORT + 'ERROR: report generation failed\n'):
            with self.assertRaises(ValueError):
                raw_rows(text)
