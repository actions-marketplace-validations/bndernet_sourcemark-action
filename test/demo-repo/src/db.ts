import { PrismaClient } from '@prisma/client';
const prisma = new PrismaClient();
export async function signup(email: string, phone: string, name: string) {
  console.log('signup', email);
  await fetch('https://api.example.com/crm', { method: 'POST', body: JSON.stringify({ email, phone }) });
  return prisma.user.create({ data: { email, phone, name } });
}
