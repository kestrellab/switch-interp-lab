pico-8 cartridge // http://www.pico-8.com
version 41
__lua__
t=0
function _update() t+=1 end
function _draw() cls(1) rectfill(t%120,60,t%120+8,68,8) end
