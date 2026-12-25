import assert from "node:assert/strict";
import { test } from "node:test";
import { suggester } from "../src/lib/didYouMean.ts";

/** Run in web/: pnpm test:didyoumean. The names go best known first, as the lists that call it give them. */
const find = suggester([
  "Wayne Gretzky", "Mario Lemieux", "Sidney Crosby", "Connor McDavid", "Michael Jordan", "Shaquille O'Neal", "Babe Ruth", "Derek Jeter", "Tom Brady", "Peyton Manning",
  "Montreal Canadiens", "Toronto Maple Leafs", "Philadelphia Phillies", "Pittsburgh Steelers", "Cincinnati Bengals", "Saskatchewan Roughriders",
  "Yankee Stadium", "Fenway Park", "Wrigley Field", "Lambeau Field", "Teemu Selänne", "Jaromír Jágr",
]);

test("a misspelled name or word of a name finds the one meant", () => {
  const meant: [string, string][] = [
    ["gretsky", "Gretzky"], ["Wayne Gretzy", "Wayne Gretzky"], ["lemiuex", "Lemieux"], ["crosbey", "Crosby"], ["mcdavdi", "McDavid"], ["jordon", "Jordan"], ["shaqille", "Shaquille"],
    ["jetter", "Jeter"], ["maning", "Manning"], ["candiens", "Canadiens"], ["montreal canadians", "Montreal Canadiens"], ["philies", "Phillies"], ["philadelpia", "Philadelphia"],
    ["pittsburg steelrs", "Pittsburgh Steelers"], ["cincinatti", "Cincinnati"], ["saskatchawan", "Saskatchewan"], ["yanke stadium", "Yankee Stadium"], ["fenwey", "Fenway"],
    ["wrigly", "Wrigley"], ["lambau", "Lambeau"], ["selanee", "Selänne"], ["jaromir jagre", "Jaromír Jágr"], ["maple leafes", "Maple Leafs"],
  ];
  assert.deepEqual(meant.map(([typed]) => find(typed)), meant.map(([, name]) => name));
});

test("nothing is suggested for nonsense, numbers, short text or text a name already holds", () => {
  for (const q of ["qwertyuiop", "zzzzzz", "xkcdvq", "blorptang", "asdfghjk", "1985", "gret2ky", "bbe", "野球", "gretz", "Wayne Gretzky"]) assert.equal(find(q), null, q);
});
