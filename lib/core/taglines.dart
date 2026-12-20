import 'dart:math';

/// Shown on the splash screen, one at random each time the app opens.
const taglines = <String>[
  'Paisa ped pe nahi ugta. Mummy sahi kehti thi.',
  'Mahine ki 20 tareekh ko yahi sawaal aata hai: kahan gaya paisa?',
  'Bas kar bhai, wallet ro raha hai.',
  'Swiggy ne phir se loot liya.',
  'Salary aayi, salary gayi. Beech mein kya hua? Yahan dekho.',
  'Har paisa ginenge, har kharcha yaad rakhenge.',
  'EMI hai, toh hum hain.',
  'Aaj ka kharcha, kal ka pachtawa.',
  'Sale thi, zaroori tha. Haan haan, pata hai.',
  'Your bank balance called. It wants to talk.',
  'Chai ₹10 ki, par Starbucks wali ₹350 ki. Hmm.',
  'Budget banaya tha. Budget ne dhoka diya.',
  '"Bas ek aur order" — famous last words.',
  'Credit card: aaj khush, kal bill.',
  'Ghar ka khana free hai. Bas yaad dila rahe hain.',
  'Paise bachao, varna KatGaya.',
  'Month end aur pocket: dono khaali.',
  'Free delivery ke liye ₹499 ka extra saaman? Classic.',
  'Kharcha kam, gyaan zyada.',
  'Subscription yaad hai? Usse toh tum yaad ho.',
];

String randomTagline([Random? random]) =>
    taglines[(random ?? Random()).nextInt(taglines.length)];
