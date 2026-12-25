#!/usr/bin/env python3
"""Prepare game files.

    dgame pkg|tar ...
"""

import hashlib
import hmac
import os
import stat
import struct
import sys
import tarfile
import zlib

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

import module_cli

FAKE_N = 0xc6cf71e7e59af0d12a2c458bf92a0ec143058bc37117801dcd497dde359d259ba0d7a0f27d6c087eaa5502682b23c644b84418eb56cf16a24803c9e74f87eb3d30c31588bf20e79dff770cde1d241e63a94f8abf5bbe601968333bfced9f474e5ff8eacb3d00bd6701f92c6dc6ac1364e76714f3dc52696ab9832c4230131bb2d8a5020d79ed96b10df8cc0cdf81954f035809570e80692efeff5277ea7528a8fbc9bebf9fbbb7798e1805e180bd50349481d353c269a2d24ccf6cf4572c104a3ffb22fd8b97e2c95ba62bcdd61b6bdb687f4bc2a05034c005e58def2467ff9340cf2d62a2a050b1f13aa83dfd80d1f9b80522afc8354590588ee33a7cbd3e27
FAKE_D = 0x7f76cd0ee2d4de051cc6d9a80e8dfa7bca1eaa271a40f8f1228735dddbfdeef8c2bcbd01fb8be23e63b2b1225c56496e11be07440b9a2666d1492c8fd31bcfa4a1b8d1fba49ed2212883098af6a00ba3d60f9b6368ccbc0c4e145b27a4a9f42bb9b87bc0e651ad1d77d46bb9ce20d126667e5e9ea2e96b90f373b8528f4411030c1397393d132258d5438249da6e7ca1c58ca5b009e0ce3ddff49d3c9715e26ac72b3c509323dbba4a226644ac78bb0e1a2743b57167aff4ab48469373d042ab9363e56c9ade5024c0237d99793f2207e0c148561bdf830912b42d456bc9c06885999079961ad7f54d1f3783404aec3937a680927dc580c7d66ffe8a7989c6b1
DK3_N = 0xd212fc335f6ddb831609628b0356273782d477853529392d526b8c4c8cfb06c1845be7d4f7bcd24e6245cd2abbd77776453655273fb3f5f98eda4befaa59aeb39bea5498d206326a58312ae0d44f90b50a7decf43a9c52672d99318e0c43e682fe0746e12e50d41f2d2f7ed908ba06b3bf2e203f4e3ffe44ffaa50435791699449158282e40f4c8d9d2cc95b1d64bf888bd4c594e76547841ee57910fb989347b97d8512a640982cf792bc951932ede890560d65c1aa78c62e54fd5f54a1f67ee5e05f61c120b4b9b4330870e4df8956ed012946775f8cb8a9f51e2eb3b9bfe009b78d28d4a6c3b81e1f07ebb4120b95b88530fddc3913d07cdc8fedf9c9a3c1
DK3_D = 0x32d903908fbdb08f572b285e0b8db3ea5cd17ea890888cdd6a80bbb1dfc1f70daa32f0b77ccb88800e8b64b0be4cd60e9b8c1e2a64e1f35cd77601415e935c94fedd4662c31b5ae2a0bc2debc3980aa7b7856970682b644ab31fcc7ddc7c26f477f65cf2ae5a442dd3ab16620419bafb90ffe23050896ecb56b2ebc09116925e308eaec7945dfd35e120f8ad3ebc08bfc036749fd5bb5208fd0666f37ab304f475295de95faa1030b20f5a1ac12ab3fecb21ad80ec8f20091cdbc55894c29cc6ce82653e5790bca98b06b4f072f677df9864f1ecfe372dbcae8c08811fc3c9891ac742824b2edc8e8d73ceb1cc01d90870873c4408ec498f815ae240ff77fc0d
NAMES = {
    0x0001: "digests",
    0x0010: "entry_keys",
    0x0020: "image_key",
    0x0080: "general_digests",
    0x0100: "metas",
    0x0200: "entry_names",
    0x0400: "license.dat",
    0x0401: "license.info",
    0x0402: "nptitle.dat",
    0x0403: "npbind.dat",
    0x0404: "selfinfo.dat",
    0x0406: "imageinfo.dat",
    0x0407: "target-deltainfo.dat",
    0x0408: "origin-deltainfo.dat",
    0x0409: "psreserved.dat",
    0x1000: "param.sfo",
    0x1001: "playgo-chunk.dat",
    0x1002: "playgo-chunk.sha",
    0x1003: "playgo-manifest.xml",
    0x1004: "pronunciation.xml",
    0x1005: "pronunciation.sig",
    0x1006: "pic1.png",
    0x1007: "pubtoolinfo.dat",
    0x1008: "app/playgo-chunk.dat",
    0x1009: "app/playgo-chunk.sha",
    0x100A: "app/playgo-manifest.xml",
    0x100B: "shareparam.json",
    0x100C: "shareoverlayimage.png",
    0x100D: "save_data.png",
    0x100E: "shareprivacyguardimage.png",
    0x1200: "icon0.png",
    0x1201: "icon0_00.png",
    0x1202: "icon0_01.png",
    0x1203: "icon0_02.png",
    0x1204: "icon0_03.png",
    0x1205: "icon0_04.png",
    0x1206: "icon0_05.png",
    0x1207: "icon0_06.png",
    0x1208: "icon0_07.png",
    0x1209: "icon0_08.png",
    0x120A: "icon0_09.png",
    0x120B: "icon0_10.png",
    0x120C: "icon0_11.png",
    0x120D: "icon0_12.png",
    0x120E: "icon0_13.png",
    0x120F: "icon0_14.png",
    0x1210: "icon0_15.png",
    0x1211: "icon0_16.png",
    0x1212: "icon0_17.png",
    0x1213: "icon0_18.png",
    0x1214: "icon0_19.png",
    0x1215: "icon0_20.png",
    0x1216: "icon0_21.png",
    0x1217: "icon0_22.png",
    0x1218: "icon0_23.png",
    0x1219: "icon0_24.png",
    0x121A: "icon0_25.png",
    0x121B: "icon0_26.png",
    0x121C: "icon0_27.png",
    0x121D: "icon0_28.png",
    0x121E: "icon0_29.png",
    0x121F: "icon0_30.png",
    0x1220: "pic0.png",
    0x1240: "snd0.at9",
    0x1241: "pic1_00.png",
    0x1242: "pic1_01.png",
    0x1243: "pic1_02.png",
    0x1244: "pic1_03.png",
    0x1245: "pic1_04.png",
    0x1246: "pic1_05.png",
    0x1247: "pic1_06.png",
    0x1248: "pic1_07.png",
    0x1249: "pic1_08.png",
    0x124A: "pic1_09.png",
    0x124B: "pic1_10.png",
    0x124C: "pic1_11.png",
    0x124D: "pic1_12.png",
    0x124E: "pic1_13.png",
    0x124F: "pic1_14.png",
    0x1250: "pic1_15.png",
    0x1251: "pic1_16.png",
    0x1252: "pic1_17.png",
    0x1253: "pic1_18.png",
    0x1254: "pic1_19.png",
    0x1255: "pic1_20.png",
    0x1256: "pic1_21.png",
    0x1257: "pic1_22.png",
    0x1258: "pic1_23.png",
    0x1259: "pic1_24.png",
    0x125A: "pic1_25.png",
    0x125B: "pic1_26.png",
    0x125C: "pic1_27.png",
    0x125D: "pic1_28.png",
    0x125E: "pic1_29.png",
    0x125F: "pic1_30.png",
    0x1260: "changeinfo/changeinfo.xml",
    0x1261: "changeinfo/changeinfo_00.xml",
    0x1262: "changeinfo/changeinfo_01.xml",
    0x1263: "changeinfo/changeinfo_02.xml",
    0x1264: "changeinfo/changeinfo_03.xml",
    0x1265: "changeinfo/changeinfo_04.xml",
    0x1266: "changeinfo/changeinfo_05.xml",
    0x1267: "changeinfo/changeinfo_06.xml",
    0x1268: "changeinfo/changeinfo_07.xml",
    0x1269: "changeinfo/changeinfo_08.xml",
    0x126A: "changeinfo/changeinfo_09.xml",
    0x126B: "changeinfo/changeinfo_10.xml",
    0x126C: "changeinfo/changeinfo_11.xml",
    0x126D: "changeinfo/changeinfo_12.xml",
    0x126E: "changeinfo/changeinfo_13.xml",
    0x126F: "changeinfo/changeinfo_14.xml",
    0x1270: "changeinfo/changeinfo_15.xml",
    0x1271: "changeinfo/changeinfo_16.xml",
    0x1272: "changeinfo/changeinfo_17.xml",
    0x1273: "changeinfo/changeinfo_18.xml",
    0x1274: "changeinfo/changeinfo_19.xml",
    0x1275: "changeinfo/changeinfo_20.xml",
    0x1276: "changeinfo/changeinfo_21.xml",
    0x1277: "changeinfo/changeinfo_22.xml",
    0x1278: "changeinfo/changeinfo_23.xml",
    0x1279: "changeinfo/changeinfo_24.xml",
    0x127A: "changeinfo/changeinfo_25.xml",
    0x127B: "changeinfo/changeinfo_26.xml",
    0x127C: "changeinfo/changeinfo_27.xml",
    0x127D: "changeinfo/changeinfo_28.xml",
    0x127E: "changeinfo/changeinfo_29.xml",
    0x127F: "changeinfo/changeinfo_30.xml",
    0x1280: "icon0.dds",
    0x1281: "icon0_00.dds",
    0x1282: "icon0_01.dds",
    0x1283: "icon0_02.dds",
    0x1284: "icon0_03.dds",
    0x1285: "icon0_04.dds",
    0x1286: "icon0_05.dds",
    0x1287: "icon0_06.dds",
    0x1288: "icon0_07.dds",
    0x1289: "icon0_08.dds",
    0x128A: "icon0_09.dds",
    0x128B: "icon0_10.dds",
    0x128C: "icon0_11.dds",
    0x128D: "icon0_12.dds",
    0x128E: "icon0_13.dds",
    0x128F: "icon0_14.dds",
    0x1290: "icon0_15.dds",
    0x1291: "icon0_16.dds",
    0x1292: "icon0_17.dds",
    0x1293: "icon0_18.dds",
    0x1294: "icon0_19.dds",
    0x1295: "icon0_20.dds",
    0x1296: "icon0_21.dds",
    0x1297: "icon0_22.dds",
    0x1298: "icon0_23.dds",
    0x1299: "icon0_24.dds",
    0x129A: "icon0_25.dds",
    0x129B: "icon0_26.dds",
    0x129C: "icon0_27.dds",
    0x129D: "icon0_28.dds",
    0x129E: "icon0_29.dds",
    0x129F: "icon0_30.dds",
    0x12A0: "pic0.dds",
    0x12C0: "pic1.dds",
    0x12C1: "pic1_00.dds",
    0x12C2: "pic1_01.dds",
    0x12C3: "pic1_02.dds",
    0x12C4: "pic1_03.dds",
    0x12C5: "pic1_04.dds",
    0x12C6: "pic1_05.dds",
    0x12C7: "pic1_06.dds",
    0x12C8: "pic1_07.dds",
    0x12C9: "pic1_08.dds",
    0x12CA: "pic1_09.dds",
    0x12CB: "pic1_10.dds",
    0x12CC: "pic1_11.dds",
    0x12CD: "pic1_12.dds",
    0x12CE: "pic1_13.dds",
    0x12CF: "pic1_14.dds",
    0x12D0: "pic1_15.dds",
    0x12D1: "pic1_16.dds",
    0x12D2: "pic1_17.dds",
    0x12D3: "pic1_18.dds",
    0x12D4: "pic1_19.dds",
    0x12D5: "pic1_20.dds",
    0x12D6: "pic1_21.dds",
    0x12D7: "pic1_22.dds",
    0x12D8: "pic1_23.dds",
    0x12D9: "pic1_24.dds",
    0x12DA: "pic1_25.dds",
    0x12DB: "pic1_26.dds",
    0x12DC: "pic1_27.dds",
    0x12DD: "pic1_28.dds",
    0x12DE: "pic1_29.dds",
    0x12DF: "pic1_30.dds",
    0x1400: "trophy/trophy00.trp",
    0x1401: "trophy/trophy01.trp",
    0x1402: "trophy/trophy02.trp",
    0x1403: "trophy/trophy03.trp",
    0x1404: "trophy/trophy04.trp",
    0x1405: "trophy/trophy05.trp",
    0x1406: "trophy/trophy06.trp",
    0x1407: "trophy/trophy07.trp",
    0x1408: "trophy/trophy08.trp",
    0x1409: "trophy/trophy09.trp",
    0x140A: "trophy/trophy10.trp",
    0x140B: "trophy/trophy11.trp",
    0x140C: "trophy/trophy12.trp",
    0x140D: "trophy/trophy13.trp",
    0x140E: "trophy/trophy14.trp",
    0x140F: "trophy/trophy15.trp",
    0x1410: "trophy/trophy16.trp",
    0x1411: "trophy/trophy17.trp",
    0x1412: "trophy/trophy18.trp",
    0x1413: "trophy/trophy19.trp",
    0x1414: "trophy/trophy20.trp",
    0x1415: "trophy/trophy21.trp",
    0x1416: "trophy/trophy22.trp",
    0x1417: "trophy/trophy23.trp",
    0x1418: "trophy/trophy24.trp",
    0x1419: "trophy/trophy25.trp",
    0x141A: "trophy/trophy26.trp",
    0x141B: "trophy/trophy27.trp",
    0x141C: "trophy/trophy28.trp",
    0x141D: "trophy/trophy29.trp",
    0x141E: "trophy/trophy30.trp",
    0x141F: "trophy/trophy31.trp",
    0x1420: "trophy/trophy32.trp",
    0x1421: "trophy/trophy33.trp",
    0x1422: "trophy/trophy34.trp",
    0x1423: "trophy/trophy35.trp",
    0x1424: "trophy/trophy36.trp",
    0x1425: "trophy/trophy37.trp",
    0x1426: "trophy/trophy38.trp",
    0x1427: "trophy/trophy39.trp",
    0x1428: "trophy/trophy40.trp",
    0x1429: "trophy/trophy41.trp",
    0x142A: "trophy/trophy42.trp",
    0x142B: "trophy/trophy43.trp",
    0x142C: "trophy/trophy44.trp",
    0x142D: "trophy/trophy45.trp",
    0x142E: "trophy/trophy46.trp",
    0x142F: "trophy/trophy47.trp",
    0x1430: "trophy/trophy48.trp",
    0x1431: "trophy/trophy49.trp",
    0x1432: "trophy/trophy50.trp",
    0x1433: "trophy/trophy51.trp",
    0x1434: "trophy/trophy52.trp",
    0x1435: "trophy/trophy53.trp",
    0x1436: "trophy/trophy54.trp",
    0x1437: "trophy/trophy55.trp",
    0x1438: "trophy/trophy56.trp",
    0x1439: "trophy/trophy57.trp",
    0x143A: "trophy/trophy58.trp",
    0x143B: "trophy/trophy59.trp",
    0x143C: "trophy/trophy60.trp",
    0x143D: "trophy/trophy61.trp",
    0x143E: "trophy/trophy62.trp",
    0x143F: "trophy/trophy63.trp",
    0x1440: "trophy/trophy64.trp",
    0x1441: "trophy/trophy65.trp",
    0x1442: "trophy/trophy66.trp",
    0x1443: "trophy/trophy67.trp",
    0x1444: "trophy/trophy68.trp",
    0x1445: "trophy/trophy69.trp",
    0x1446: "trophy/trophy70.trp",
    0x1447: "trophy/trophy71.trp",
    0x1448: "trophy/trophy72.trp",
    0x1449: "trophy/trophy73.trp",
    0x144A: "trophy/trophy74.trp",
    0x144B: "trophy/trophy75.trp",
    0x144C: "trophy/trophy76.trp",
    0x144D: "trophy/trophy77.trp",
    0x144E: "trophy/trophy78.trp",
    0x144F: "trophy/trophy79.trp",
    0x1450: "trophy/trophy80.trp",
    0x1451: "trophy/trophy81.trp",
    0x1452: "trophy/trophy82.trp",
    0x1453: "trophy/trophy83.trp",
    0x1454: "trophy/trophy84.trp",
    0x1455: "trophy/trophy85.trp",
    0x1456: "trophy/trophy86.trp",
    0x1457: "trophy/trophy87.trp",
    0x1458: "trophy/trophy88.trp",
    0x1459: "trophy/trophy89.trp",
    0x145A: "trophy/trophy90.trp",
    0x145B: "trophy/trophy91.trp",
    0x145C: "trophy/trophy92.trp",
    0x145D: "trophy/trophy93.trp",
    0x145E: "trophy/trophy94.trp",
    0x145F: "trophy/trophy95.trp",
    0x1460: "trophy/trophy96.trp",
    0x1461: "trophy/trophy97.trp",
    0x1462: "trophy/trophy98.trp",
    0x1463: "trophy/trophy99.trp",
    0x1600: "keymap_rp/001.png",
    0x1601: "keymap_rp/002.png",
    0x1602: "keymap_rp/003.png",
    0x1603: "keymap_rp/004.png",
    0x1604: "keymap_rp/005.png",
    0x1605: "keymap_rp/006.png",
    0x1606: "keymap_rp/007.png",
    0x1607: "keymap_rp/008.png",
    0x1608: "keymap_rp/009.png",
    0x1609: "keymap_rp/010.png",
    0x1610: "keymap_rp/00/001.png",
    0x1611: "keymap_rp/00/002.png",
    0x1612: "keymap_rp/00/003.png",
    0x1613: "keymap_rp/00/004.png",
    0x1614: "keymap_rp/00/005.png",
    0x1615: "keymap_rp/00/006.png",
    0x1616: "keymap_rp/00/007.png",
    0x1617: "keymap_rp/00/008.png",
    0x1618: "keymap_rp/00/009.png",
    0x1619: "keymap_rp/00/010.png",
    0x1620: "keymap_rp/01/001.png",
    0x1621: "keymap_rp/01/002.png",
    0x1622: "keymap_rp/01/003.png",
    0x1623: "keymap_rp/01/004.png",
    0x1624: "keymap_rp/01/005.png",
    0x1625: "keymap_rp/01/006.png",
    0x1626: "keymap_rp/01/007.png",
    0x1627: "keymap_rp/01/008.png",
    0x1628: "keymap_rp/01/009.png",
    0x1629: "keymap_rp/01/010.png",
    0x1630: "keymap_rp/02/001.png",
    0x1631: "keymap_rp/02/002.png",
    0x1632: "keymap_rp/02/003.png",
    0x1633: "keymap_rp/02/004.png",
    0x1634: "keymap_rp/02/005.png",
    0x1635: "keymap_rp/02/006.png",
    0x1636: "keymap_rp/02/007.png",
    0x1637: "keymap_rp/02/008.png",
    0x1638: "keymap_rp/02/009.png",
    0x1639: "keymap_rp/02/010.png",
    0x1640: "keymap_rp/03/001.png",
    0x1641: "keymap_rp/03/002.png",
    0x1642: "keymap_rp/03/003.png",
    0x1643: "keymap_rp/03/004.png",
    0x1644: "keymap_rp/03/005.png",
    0x1645: "keymap_rp/03/006.png",
    0x1646: "keymap_rp/03/007.png",
    0x1647: "keymap_rp/03/008.png",
    0x1648: "keymap_rp/03/0010.png",
    0x1650: "keymap_rp/04/001.png",
    0x1651: "keymap_rp/04/002.png",
    0x1652: "keymap_rp/04/003.png",
    0x1653: "keymap_rp/04/004.png",
    0x1654: "keymap_rp/04/005.png",
    0x1655: "keymap_rp/04/006.png",
    0x1656: "keymap_rp/04/007.png",
    0x1657: "keymap_rp/04/008.png",
    0x1658: "keymap_rp/04/009.png",
    0x1659: "keymap_rp/04/010.png",
    0x1660: "keymap_rp/05/001.png",
    0x1661: "keymap_rp/05/002.png",
    0x1662: "keymap_rp/05/003.png",
    0x1663: "keymap_rp/05/004.png",
    0x1664: "keymap_rp/05/005.png",
    0x1665: "keymap_rp/05/006.png",
    0x1666: "keymap_rp/05/007.png",
    0x1667: "keymap_rp/05/008.png",
    0x1668: "keymap_rp/05/009.png",
    0x1669: "keymap_rp/05/010.png",
    0x1670: "keymap_rp/06/001.png",
    0x1671: "keymap_rp/06/002.png",
    0x1672: "keymap_rp/06/003.png",
    0x1673: "keymap_rp/06/004.png",
    0x1674: "keymap_rp/06/005.png",
    0x1675: "keymap_rp/06/006.png",
    0x1676: "keymap_rp/06/007.png",
    0x1677: "keymap_rp/06/008.png",
    0x1678: "keymap_rp/06/009.png",
    0x1679: "keymap_rp/06/010.png",
    0x1680: "keymap_rp/07/001.png",
    0x1681: "keymap_rp/07/002.png",
    0x1682: "keymap_rp/07/003.png",
    0x1683: "keymap_rp/07/004.png",
    0x1684: "keymap_rp/07/005.png",
    0x1685: "keymap_rp/07/006.png",
    0x1686: "keymap_rp/07/007.png",
    0x1687: "keymap_rp/07/008.png",
    0x1688: "keymap_rp/07/009.png",
    0x1689: "keymap_rp/07/010.png",
    0x1690: "keymap_rp/08/001.png",
    0x1691: "keymap_rp/08/002.png",
    0x1692: "keymap_rp/08/003.png",
    0x1693: "keymap_rp/08/004.png",
    0x1694: "keymap_rp/08/005.png",
    0x1695: "keymap_rp/08/006.png",
    0x1696: "keymap_rp/08/007.png",
    0x1697: "keymap_rp/08/008.png",
    0x1698: "keymap_rp/08/009.png",
    0x1699: "keymap_rp/08/010.png",
    0x16A0: "keymap_rp/09/001.png",
    0x16A1: "keymap_rp/09/002.png",
    0x16A2: "keymap_rp/09/003.png",
    0x16A3: "keymap_rp/09/004.png",
    0x16A4: "keymap_rp/09/005.png",
    0x16A5: "keymap_rp/09/006.png",
    0x16A6: "keymap_rp/09/007.png",
    0x16A7: "keymap_rp/09/008.png",
    0x16A8: "keymap_rp/09/009.png",
    0x16A9: "keymap_rp/09/010.png",
    0x16B0: "keymap_rp/10/001.png",
    0x16B1: "keymap_rp/10/002.png",
    0x16B2: "keymap_rp/10/003.png",
    0x16B3: "keymap_rp/10/004.png",
    0x16B4: "keymap_rp/10/005.png",
    0x16B5: "keymap_rp/10/006.png",
    0x16B6: "keymap_rp/10/007.png",
    0x16B7: "keymap_rp/10/008.png",
    0x16B8: "keymap_rp/10/009.png",
    0x16B9: "keymap_rp/10/010.png",
    0x16C0: "keymap_rp/11/001.png",
    0x16C1: "keymap_rp/11/002.png",
    0x16C2: "keymap_rp/11/003.png",
    0x16C3: "keymap_rp/11/004.png",
    0x16C4: "keymap_rp/11/005.png",
    0x16C5: "keymap_rp/11/006.png",
    0x16C6: "keymap_rp/11/007.png",
    0x16C7: "keymap_rp/11/008.png",
    0x16C8: "keymap_rp/11/009.png",
    0x16C9: "keymap_rp/11/010.png",
    0x16D0: "keymap_rp/12/001.png",
    0x16D1: "keymap_rp/12/002.png",
    0x16D2: "keymap_rp/12/003.png",
    0x16D3: "keymap_rp/12/004.png",
    0x16D4: "keymap_rp/12/005.png",
    0x16D5: "keymap_rp/12/006.png",
    0x16D6: "keymap_rp/12/007.png",
    0x16D7: "keymap_rp/12/008.png",
    0x16D8: "keymap_rp/12/009.png",
    0x16D9: "keymap_rp/12/010.png",
    0x16E0: "keymap_rp/13/001.png",
    0x16E1: "keymap_rp/13/002.png",
    0x16E2: "keymap_rp/13/003.png",
    0x16E3: "keymap_rp/13/004.png",
    0x16E4: "keymap_rp/13/005.png",
    0x16E5: "keymap_rp/13/006.png",
    0x16E6: "keymap_rp/13/007.png",
    0x16E7: "keymap_rp/13/008.png",
    0x16E8: "keymap_rp/13/009.png",
    0x16E9: "keymap_rp/13/010.png",
    0x16F0: "keymap_rp/14/001.png",
    0x16F1: "keymap_rp/14/002.png",
    0x16F2: "keymap_rp/14/003.png",
    0x16F3: "keymap_rp/14/004.png",
    0x16F4: "keymap_rp/14/005.png",
    0x16F5: "keymap_rp/14/006.png",
    0x16F6: "keymap_rp/14/007.png",
    0x16F7: "keymap_rp/14/008.png",
    0x16F8: "keymap_rp/14/009.png",
    0x16F9: "keymap_rp/14/010.png",
    0x1700: "keymap_rp/15/001.png",
    0x1701: "keymap_rp/15/002.png",
    0x1702: "keymap_rp/15/003.png",
    0x1703: "keymap_rp/15/004.png",
    0x1704: "keymap_rp/15/005.png",
    0x1705: "keymap_rp/15/006.png",
    0x1706: "keymap_rp/15/007.png",
    0x1707: "keymap_rp/15/008.png",
    0x1708: "keymap_rp/15/009.png",
    0x1709: "keymap_rp/15/010.png",
    0x1710: "keymap_rp/16/001.png",
    0x1711: "keymap_rp/16/002.png",
    0x1712: "keymap_rp/16/003.png",
    0x1713: "keymap_rp/16/004.png",
    0x1714: "keymap_rp/16/005.png",
    0x1715: "keymap_rp/16/006.png",
    0x1716: "keymap_rp/16/007.png",
    0x1717: "keymap_rp/16/008.png",
    0x1718: "keymap_rp/16/009.png",
    0x1719: "keymap_rp/16/010.png",
    0x1720: "keymap_rp/17/001.png",
    0x1721: "keymap_rp/17/002.png",
    0x1722: "keymap_rp/17/003.png",
    0x1723: "keymap_rp/17/004.png",
    0x1724: "keymap_rp/17/005.png",
    0x1725: "keymap_rp/17/006.png",
    0x1726: "keymap_rp/17/007.png",
    0x1727: "keymap_rp/17/008.png",
    0x1728: "keymap_rp/17/009.png",
    0x1729: "keymap_rp/17/010.png",
    0x1730: "keymap_rp/18/001.png",
    0x1731: "keymap_rp/18/002.png",
    0x1732: "keymap_rp/18/003.png",
    0x1733: "keymap_rp/18/004.png",
    0x1734: "keymap_rp/18/005.png",
    0x1735: "keymap_rp/18/006.png",
    0x1736: "keymap_rp/18/007.png",
    0x1737: "keymap_rp/18/008.png",
    0x1738: "keymap_rp/18/009.png",
    0x1739: "keymap_rp/18/010.png",
    0x1740: "keymap_rp/19/001.png",
    0x1741: "keymap_rp/19/002.png",
    0x1742: "keymap_rp/19/003.png",
    0x1743: "keymap_rp/19/004.png",
    0x1744: "keymap_rp/19/005.png",
    0x1745: "keymap_rp/19/006.png",
    0x1746: "keymap_rp/19/007.png",
    0x1747: "keymap_rp/19/008.png",
    0x1748: "keymap_rp/19/009.png",
    0x1749: "keymap_rp/19/010.png",
    0x1750: "keymap_rp/20/001.png",
    0x1751: "keymap_rp/20/002.png",
    0x1752: "keymap_rp/20/003.png",
    0x1753: "keymap_rp/20/004.png",
    0x1754: "keymap_rp/20/005.png",
    0x1755: "keymap_rp/20/006.png",
    0x1756: "keymap_rp/20/007.png",
    0x1757: "keymap_rp/20/008.png",
    0x1758: "keymap_rp/20/009.png",
    0x1759: "keymap_rp/20/010.png",
    0x1760: "keymap_rp/21/001.png",
    0x1761: "keymap_rp/21/002.png",
    0x1762: "keymap_rp/21/003.png",
    0x1763: "keymap_rp/21/004.png",
    0x1764: "keymap_rp/21/005.png",
    0x1765: "keymap_rp/21/006.png",
    0x1766: "keymap_rp/21/007.png",
    0x1767: "keymap_rp/21/008.png",
    0x1768: "keymap_rp/21/009.png",
    0x1769: "keymap_rp/21/010.png",
    0x1770: "keymap_rp/22/001.png",
    0x1771: "keymap_rp/22/002.png",
    0x1772: "keymap_rp/22/003.png",
    0x1773: "keymap_rp/22/004.png",
    0x1774: "keymap_rp/22/005.png",
    0x1775: "keymap_rp/22/006.png",
    0x1776: "keymap_rp/22/007.png",
    0x1777: "keymap_rp/22/008.png",
    0x1778: "keymap_rp/22/009.png",
    0x1779: "keymap_rp/22/010.png",
    0x1780: "keymap_rp/23/001.png",
    0x1781: "keymap_rp/23/002.png",
    0x1782: "keymap_rp/23/003.png",
    0x1783: "keymap_rp/23/004.png",
    0x1784: "keymap_rp/23/005.png",
    0x1785: "keymap_rp/23/006.png",
    0x1786: "keymap_rp/23/007.png",
    0x1787: "keymap_rp/23/008.png",
    0x1788: "keymap_rp/23/009.png",
    0x1789: "keymap_rp/23/010.png",
    0x1790: "keymap_rp/24/001.png",
    0x1791: "keymap_rp/24/002.png",
    0x1792: "keymap_rp/24/003.png",
    0x1793: "keymap_rp/24/004.png",
    0x1794: "keymap_rp/24/005.png",
    0x1795: "keymap_rp/24/006.png",
    0x1796: "keymap_rp/24/007.png",
    0x1797: "keymap_rp/24/008.png",
    0x1798: "keymap_rp/24/009.png",
    0x1799: "keymap_rp/24/010.png",
    0x17A0: "keymap_rp/25/001.png",
    0x17A1: "keymap_rp/25/002.png",
    0x17A2: "keymap_rp/25/003.png",
    0x17A3: "keymap_rp/25/004.png",
    0x17A4: "keymap_rp/25/005.png",
    0x17A5: "keymap_rp/25/006.png",
    0x17A6: "keymap_rp/25/007.png",
    0x17A7: "keymap_rp/25/008.png",
    0x17A8: "keymap_rp/25/009.png",
    0x17A9: "keymap_rp/25/010.png",
    0x17B0: "keymap_rp/26/001.png",
    0x17B1: "keymap_rp/26/002.png",
    0x17B2: "keymap_rp/26/003.png",
    0x17B3: "keymap_rp/26/004.png",
    0x17B4: "keymap_rp/26/005.png",
    0x17B5: "keymap_rp/26/006.png",
    0x17B6: "keymap_rp/26/007.png",
    0x17B7: "keymap_rp/26/008.png",
    0x17B8: "keymap_rp/26/009.png",
    0x17B9: "keymap_rp/26/010.png",
    0x17C0: "keymap_rp/27/001.png",
    0x17C1: "keymap_rp/27/002.png",
    0x17C2: "keymap_rp/27/003.png",
    0x17C3: "keymap_rp/27/004.png",
    0x17C4: "keymap_rp/27/005.png",
    0x17C5: "keymap_rp/27/006.png",
    0x17C6: "keymap_rp/27/007.png",
    0x17C7: "keymap_rp/27/008.png",
    0x17C8: "keymap_rp/27/009.png",
    0x17C9: "keymap_rp/27/010.png",
    0x17D0: "keymap_rp/28/001.png",
    0x17D1: "keymap_rp/28/002.png",
    0x17D2: "keymap_rp/28/003.png",
    0x17D3: "keymap_rp/28/004.png",
    0x17D4: "keymap_rp/28/005.png",
    0x17D5: "keymap_rp/28/006.png",
    0x17D6: "keymap_rp/28/007.png",
    0x17D7: "keymap_rp/28/008.png",
    0x17D8: "keymap_rp/28/009.png",
    0x17D9: "keymap_rp/28/010.png",
    0x17E0: "keymap_rp/29/001.png",
    0x17E1: "keymap_rp/29/002.png",
    0x17E2: "keymap_rp/29/003.png",
    0x17E3: "keymap_rp/29/004.png",
    0x17E4: "keymap_rp/29/005.png",
    0x17E5: "keymap_rp/29/006.png",
    0x17E6: "keymap_rp/29/007.png",
    0x17E7: "keymap_rp/29/008.png",
    0x17E8: "keymap_rp/29/009.png",
    0x17E9: "keymap_rp/29/010.png",
    0x17F0: "keymap_rp/30/001.png",
    0x17F1: "keymap_rp/30/002.png",
    0x17F2: "keymap_rp/30/003.png",
    0x17F3: "keymap_rp/30/004.png",
    0x17F4: "keymap_rp/30/005.png",
    0x17F5: "keymap_rp/30/006.png",
    0x17F6: "keymap_rp/30/007.png",
    0x17F7: "keymap_rp/30/008.png",
    0x17F8: "keymap_rp/30/009.png",
    0x17F9: "keymap_rp/30/010.png",
}
PKG_MAGIC = 0x7F434E54
PFSC_MAGIC = b"PFSC"
PFS_FILE = 2
PFS_DIR = 3
INODE_SIZE = 0xA8
INODE_FORMAT = "<HHIqq4q4IIIQQII"
FLAGS = (
    (0x100000, "FIRST_PATCH"),
    (0x200000, "PATCHGO"),
    (0x400000, "REMASTER"),
    (0x800000, "PS_CLOUD"),
    (0x2000000, "GD_AC"),
    (0x4000000, "NON_GAME"),
    (0x8000000, "UNKNOWN_0x8000000"),
    (0x40000000, "SUBSEQUENT_PATCH"),
    (0x41000000, "DELTA_PATCH"),
    (0x60000000, "CUMULATIVE_PATCH"),
)


class PkgError(Exception):
    pass


def rsa_decrypt(n, d, data):
    block = pow(int.from_bytes(data, "big"), d, n).to_bytes(256, "big")
    if block[0] != 0 or block[1] != 2:
        raise PkgError("RSA block is not PKCS#1 v1.5: not a fake PKG (retail packages are not supported)")
    end = block.find(b"\x00", 2)
    if end < 0:
        raise PkgError("RSA block has no separator: not a fake PKG (retail packages are not supported)")
    return block[end + 1:]


def aes_cbc_decrypt(key, iv, data):
    decryptor = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
    return decryptor.update(data) + decryptor.finalize()


def entry_key(entry_raw, dk3):
    digest = hashlib.sha256(entry_raw + dk3).digest()
    return digest[16:32], digest[0:16]


def pfs_keys(ekpfs, seed):
    digest = hmac.new(ekpfs, struct.pack("<I", 1) + seed, hashlib.sha256).digest()
    return digest[16:32], digest[0:16]


def read_sfo(data):
    if len(data) < 20 or data[0:4] != b"\x00PSF":
        return {}
    key_table, data_table, count = struct.unpack_from("<III", data, 8)
    result = {}
    for i in range(count):
        key_off, fmt, length, _, data_off = struct.unpack_from("<HHIII", data, 20 + i * 16)
        key_start = key_table + key_off
        key = data[key_start:data.index(b"\x00", key_start)].decode("utf-8", "replace")
        value = data[data_table + data_off:data_table + data_off + length]
        if fmt == 0x0404:
            result[key] = struct.unpack("<I", value[:4])[0]
        else:
            result[key] = value.split(b"\x00")[0].decode("utf-8", "replace")
    return result


def safe_name(name):
    if name in ("", ".", "..") or "/" in name or "\x00" in name:
        raise PkgError("unsafe name in the PKG: %r" % name)
    return name


class Pfs:
    def __init__(self, file, base, size, data_key, tweak_key):
        self.file = file
        self.base = base
        self.size = size
        self.key = data_key + tweak_key

    def read(self, offset, length):
        start = offset & ~0xFFF
        end = (offset + length + 0xFFF) & ~0xFFF
        self.file.seek(self.base + start)
        raw = self.file.read(end - start)
        raw = raw + b"\x00" * ((end - start) - len(raw))
        out = bytearray()
        for i in range(0, len(raw), 0x1000):
            tweak = ((start + i) // 0x1000).to_bytes(16, "little")
            decryptor = Cipher(algorithms.AES(self.key), modes.XTS(tweak)).decryptor()
            out += decryptor.update(raw[i:i + 0x1000])
        return bytes(out[offset - start:offset - start + length])


class Pfsc:
    def __init__(self, pfs, offset):
        self.pfs = pfs
        self.offset = offset
        header = pfs.read(offset, 0x30)
        self.block_size, self.block_offsets, _, self.data_length = struct.unpack_from("<qqQq", header, 0x10)
        if self.block_size <= 0 or self.block_size > 0x100000:
            raise PkgError("bad PFSC block size")
        self.count = self.data_length // self.block_size
        table = pfs.read(offset + self.block_offsets, (self.count + 1) * 8)
        self.table = struct.unpack("<%dQ" % (self.count + 1), table)
        self.cache_index = -1
        self.cache_data = b""

    def block(self, index):
        if index == self.cache_index:
            return self.cache_data
        if index < 0 or index >= self.count:
            raise PkgError("PFSC block out of range")
        start = self.table[index]
        length = self.table[index + 1] - start
        if length == 0:
            data = b"\x00" * self.block_size
        else:
            raw = self.pfs.read(self.offset + start, length)
            if length == self.block_size:
                data = raw
            elif length < self.block_size:
                data = zlib.decompressobj().decompress(raw)
                data = data + b"\x00" * (self.block_size - len(data))
            else:
                raise PkgError("PFSC block larger than its size")
        self.cache_index = index
        self.cache_data = data
        return data


class Inner:
    def __init__(self, pfsc):
        self.pfsc = pfsc
        self.block_size = pfsc.block_size
        superblock = pfsc.block(0)
        self.dinode_count = struct.unpack_from("<q", superblock, 0x30)[0]
        self.superroot = struct.unpack_from("<q", superblock, 0x48)[0]
        self.per_block = self.block_size // INODE_SIZE
        if self.dinode_count <= 0 or self.dinode_count > 0x1000000:
            raise PkgError("bad inode count: wrong keys or not a PS4 PFS")

    def inode(self, index):
        if index < 0 or index >= self.dinode_count:
            raise PkgError("inode out of range")
        block = self.pfsc.block(1 + index // self.per_block)
        fields = struct.unpack_from(INODE_FORMAT, block, (index % self.per_block) * INODE_SIZE)
        return {"mode": fields[0], "size": fields[3], "blocks": fields[-2], "loc": fields[-1]}

    def read_data(self, node):
        out = bytearray()
        for i in range(node["blocks"]):
            out += self.pfsc.block(node["loc"] + i)
        return bytes(out[:node["size"]])

    def list_dir(self, node):
        data = self.read_data(node)
        entries = []
        pos = 0
        while pos + 16 <= len(data):
            ino, kind, name_len, ent_size = struct.unpack_from("<iiii", data, pos)
            if ent_size <= 0:
                break
            name = data[pos + 16:pos + 16 + name_len].decode("utf-8", "replace")
            if kind == PFS_FILE or kind == PFS_DIR:
                entries.append((name, ino, kind))
            pos = pos + ent_size
        return entries

    def write_file(self, node, path, progress):
        remaining = node["size"]
        with open(path, "wb") as out:
            for i in range(node["blocks"]):
                data = self.pfsc.block(node["loc"] + i)
                out.write(data[:remaining])
                remaining = remaining - min(remaining, len(data))
                if progress:
                    progress(i + 1, node["blocks"])

    def extract_dir(self, ino, path, log):
        os.makedirs(path, exist_ok=True)
        for name, child, kind in self.list_dir(self.inode(ino)):
            target = os.path.join(path, safe_name(name))
            if kind == PFS_DIR:
                self.extract_dir(child, target, log)
            else:
                node = self.inode(child)
                log(target, node["size"])
                self.write_file(node, target, None)


class Pkg:
    def __init__(self, path):
        self.path = path
        self.file = open(path, "rb")
        head = self.file.read(0x440)
        if len(head) < 0x440 or struct.unpack(">I", head[0:4])[0] != PKG_MAGIC:
            raise PkgError("not a PS4 PKG (bad magic)")
        self.head = head
        self.file_size = os.path.getsize(path)
        self.entry_count = struct.unpack(">I", head[0x10:0x14])[0]
        self.table_offset = struct.unpack(">I", head[0x18:0x1C])[0]
        self.content_offset, self.content_size = struct.unpack(">QQ", head[0x30:0x40])
        self.content_id = head[0x40:0x64].split(b"\x00")[0].decode("ascii", "replace")
        self.content_flags = struct.unpack(">I", head[0x78:0x7C])[0]
        self.pfs_offset, self.pfs_size = struct.unpack(">QQ", head[0x410:0x420])
        self.pkg_size = struct.unpack(">Q", head[0x430:0x438])[0]
        self.pfs_cache_size = struct.unpack(">I", head[0x43C:0x440])[0]
        self.title_id = head[0x47:0x50].decode("ascii", "replace")
        self.entries = self.read_entries()

    def read_entries(self):
        self.file.seek(self.table_offset)
        raw = self.file.read(self.entry_count * 32)
        if len(raw) != self.entry_count * 32:
            raise PkgError("truncated entry table")
        entries = []
        for i in range(self.entry_count):
            chunk = raw[i * 32:i * 32 + 32]
            ident, name_off, flags1, flags2, offset, size = struct.unpack(">6I", chunk[:24])
            entries.append({"id": ident, "flags1": flags1, "flags2": flags2, "offset": offset, "size": size, "raw": chunk})
        return entries

    def flag_names(self):
        return [name for bit, name in FLAGS if self.content_flags & bit]

    def entry_data(self, entry):
        self.file.seek(entry["offset"])
        data = self.file.read(entry["size"])
        if len(data) != entry["size"]:
            raise PkgError("entry %#x is truncated" % entry["id"])
        return data

    def sfo(self):
        for entry in self.entries:
            if entry["id"] == 0x1000:
                return read_sfo(self.entry_data(entry))
        return {}

    def info(self):
        sfo = self.sfo()
        lines = [
            "file          %s" % self.path,
            "content id    %s" % self.content_id,
            "title id      %s" % self.title_id,
            "title         %s" % sfo.get("TITLE", ""),
            "app version   %s" % sfo.get("APP_VER", ""),
            "category      %s" % sfo.get("CATEGORY", ""),
            "flags         %s" % (", ".join(self.flag_names()) or "-"),
            "pkg size      %d" % self.pkg_size,
            "entries       %d" % self.entry_count,
        ]
        return "\n".join(lines)

    def extract(self, out_dir, log):
        if self.pkg_size > self.file_size:
            raise PkgError("the file is smaller than the PKG says (truncated download?)")
        if self.content_offset + self.content_size > self.pkg_size:
            raise PkgError("content is bigger than the PKG")
        sce_sys = os.path.join(out_dir, "sce_sys")
        os.makedirs(sce_sys, exist_ok=True)
        by_id = {entry["id"]: entry for entry in self.entries}
        if 0x10 not in by_id or 0x20 not in by_id:
            raise PkgError("the PKG has no key entries")
        keys = self.entry_data(by_id[0x10])
        slot3 = keys[0x20 + 7 * 0x20 + 3 * 0x100:0x20 + 7 * 0x20 + 4 * 0x100]
        dk3 = rsa_decrypt(DK3_N, DK3_D, slot3)
        if len(dk3) != 32:
            raise PkgError("derived key 3 has the wrong size")
        image_key = self.entry_data(by_id[0x20])
        key, iv = entry_key(by_id[0x20]["raw"], dk3)
        ekpfs = rsa_decrypt(FAKE_N, FAKE_D, aes_cbc_decrypt(key, iv, image_key[:256]))
        if len(ekpfs) != 32:
            raise PkgError("ekpfs has the wrong size: not a fake PKG (retail packages are not supported)")
        for entry in self.entries:
            name = NAMES.get(entry["id"], str(entry["id"]))
            data = self.entry_data(entry)
            encrypted = entry["flags1"] & 0x80000000 != 0
            key_index = (entry["flags2"] >> 12) & 0xF
            if encrypted and key_index == 3 and entry["id"] not in (0x10, 0x20) and len(data) > 0:
                key, iv = entry_key(entry["raw"], dk3)
                self.file.seek(entry["offset"])
                padded = self.file.read(len(data) + (-len(data)) % 16)
                if len(padded) % 16 != 0:
                    padded = padded[:len(padded) - len(padded) % 16]
                data = aes_cbc_decrypt(key, iv, padded)[:entry["size"]]
            target = os.path.join(sce_sys, *[safe_name(part) for part in name.split("/")])
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with open(target, "wb") as out:
                out.write(data)
        self.file.seek(self.pfs_offset + 0x370)
        seed = self.file.read(16)
        data_key, tweak_key = pfs_keys(ekpfs, seed)
        pfs = Pfs(self.file, self.pfs_offset, self.pfs_size, data_key, tweak_key)
        pfsc_offset = -1
        limit = min(self.pfs_size, max(self.pfs_cache_size * 2, 0x40000))
        for offset in range(0x20000, limit, 0x10000):
            if pfs.read(offset, 4) == PFSC_MAGIC:
                pfsc_offset = offset
                break
        if pfsc_offset < 0:
            raise PkgError("no PFSC found: wrong keys or not a PS4 PFS")
        inner = Inner(Pfsc(pfs, pfsc_offset))
        root = inner.list_dir(inner.inode(inner.superroot))
        uroot = [ino for name, ino, kind in root if name == "uroot" and kind == PFS_DIR]
        if len(uroot) != 1:
            raise PkgError("no uroot folder in the PFS")
        inner.extract_dir(uroot[0], out_dir, log)


def main_pkg(argv):
    parser = module_cli.Parser("extracts a PS4 fake PKG", "input", "output", required=("input", ), prog="dgame pkg")
    parser.add("-s", "--info", action="store_true", help="print the package data and extract nothing")
    options = parser.parse(argv)
    try:
        pkg = Pkg(options.input)
        if options.info:
            print(pkg.info())
            return 0
        out_dir = options.output if options.output else os.path.join(os.path.dirname(os.path.abspath(options.input)), pkg.title_id)
        print(pkg.info())
        print("extracting to %s" % out_dir)
        count = [0]

        def log(path, size):
            count[0] = count[0] + 1
            sys.stderr.write("\r%d files  %s\x1b[K" % (count[0], os.path.relpath(path, out_dir)))

        pkg.extract(out_dir, log)
        sys.stderr.write("\r%d files extracted\x1b[K\n" % count[0])
        return 0
    except (PkgError, OSError, zlib.error, struct.error) as error:
        module_cli.die(str(error), 1)


def entries(root):
    result = []
    for folder, dirs, files in os.walk(root):
        dirs.sort()
        relative = os.path.relpath(folder, root)
        if relative != ".":
            result.append((folder, relative.replace(os.sep, "/"), True))
        for name in sorted(files):
            path = os.path.join(folder, name)
            if os.path.islink(path) or not os.path.isfile(path):
                raise ValueError("not a regular file: %s" % path)
            result.append((path, os.path.relpath(path, root).replace(os.sep, "/"), False))
    return result


def pack(root, output, log):
    items = entries(root)
    temp = output + ".tmp"
    if os.path.exists(output):
        raise ValueError("%s already exists" % output)
    try:
        with tarfile.open(temp, "w", format=tarfile.PAX_FORMAT) as archive:
            for path, name, is_dir in items:
                info = tarfile.TarInfo(name)
                info.mtime = 0
                info.uid = 0
                info.gid = 0
                info.uname = ""
                info.gname = ""
                if is_dir:
                    info.type = tarfile.DIRTYPE
                    info.mode = 0o555
                    archive.addfile(info)
                else:
                    info.size = os.path.getsize(path)
                    info.mode = 0o555 if os.stat(path).st_mode & stat.S_IXUSR else 0o444
                    with open(path, "rb") as source:
                        archive.addfile(info, source)
                    log(name)
        os.chmod(temp, 0o444)
        os.rename(temp, output)
    except BaseException:
        if os.path.exists(temp):
            os.remove(temp)
        raise
    return len(items)


def main_tar(argv):
    parser = module_cli.Parser("packs a folder into one read-only .tar file", "input", "output", required=("input", ), prog="dgame tar")
    parser.add("-l", "--list", action="store_true", help="list the files of the .tar given with -i and pack nothing")
    options = parser.parse(argv)
    try:
        if options.list:
            with tarfile.open(options.input, "r") as archive:
                for member in archive:
                    print("%12d  %s%s" % (member.size, member.name, "/" if member.isdir() else ""))
            return 0
        root = os.path.abspath(options.input)
        if not os.path.isdir(root):
            raise ValueError("%s is not a folder" % options.input)
        output = options.output if options.output else root.rstrip(os.sep) + ".tar"
        count = [0]

        def log(name):
            count[0] = count[0] + 1
            sys.stderr.write("\r%d files  %s\x1b[K" % (count[0], name))

        total = pack(root, output, log)
        sys.stderr.write("\r%d entries packed into %s\x1b[K\n" % (total, output))
        return 0
    except (ValueError, OSError, tarfile.TarError) as error:
        module_cli.die(str(error), 1)

COMMANDS = {
    "pkg": main_pkg,
    "tar": main_tar,
}


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        usage = "usage: dgame " + "|".join(COMMANDS) + " ... (each one has its own -h)"
        if len(sys.argv) > 1 and sys.argv[1] in ("-h", "--help"):
            print(usage)
            return 0
        module_cli.die(usage, 2)
    return COMMANDS[sys.argv[1]](sys.argv[2:])


if __name__ == "__main__":
    module_cli.entry(lambda: sys.exit(main()))
