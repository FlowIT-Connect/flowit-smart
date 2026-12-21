#include "door_logic.h"
#include <fstream>
#include <ctime>
#include <cstdio>
using namespace door;
int main(){ std::ifstream f("out/app_open.txt"); std::string cmd, nonce; std::getline(f,cmd); std::getline(f,nonce);
 std::ifstream s("out/setup.txt"); std::string su; std::getline(s,su); SetupData d; parseSetup(su,d);
 KeyCmd c; bool p=parseKeyCmd(cmd,c); std::set<uint32_t> none;
 KeyCheck k=checkKey(c,d.doorKey,d.uid,nonce,(uint64_t)time(nullptr),true,none,false);
 printf("%s: commande OPEN fabriquée comme l'appli acceptée par la porte (%s)\n", p&&k==KeyCheck::Ok?"OK":"ÉCHEC", keyCheckCode(k)); return !(p&&k==KeyCheck::Ok);}
